import AVFoundation
import Observation
import Speech

/// 聽一句話並轉成文字：系統內建的語音辨識（SpeechTranscriber），全程在裝置上，不上傳、不存檔。
/// 不支援的機型回報 `.unavailable`，由畫面改用打字（系統的聽寫辨識器會漏掉數字，標錯段落比不能用更糟，所以不拿來備援）。
@Observable
@MainActor
final class VoiceListener {
    enum State: Equatable {
        case idle
        case preparing(String)
        case listening
        case unavailable(String, openSettings: Bool = false)
    }

    private(set) var state: State = .idle
    /// 目前聽到的文字（說話途中會一直修正）
    private(set) var text = ""

    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var engine: AVAudioEngine?

    /// 開始聽，直到 `finish()`、畫面關閉（工作取消）或出錯
    func run() async {
        text = ""
        state = .preparing("準備中…")
        do {
            guard SpeechTranscriber.isAvailable,
                  let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "zh-TW")) else {
                state = .unavailable("這台裝置不支援語音辨識，請直接輸入")
                return
            }
            #if os(iOS)
            guard await AVAudioApplication.requestRecordPermission() else {
                state = .unavailable("沒有麥克風權限，請直接輸入，或到設定開啟麥克風", openSettings: true)
                return
            }
            #endif
            let transcriber = SpeechTranscriber(locale: locale, preset: .progressiveTranscription)
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                state = .preparing("第一次使用，正在下載語音辨識資料…")
                try await request.downloadAndInstall()
            }
            guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
                state = .unavailable("語音辨識目前無法使用，請直接輸入")
                return
            }
            let analyzer = SpeechAnalyzer(modules: [transcriber])
            let context = AnalysisContext()
            context.contextualStrings[.general] = ["剛剛", "往前", "往後", "前後", "到現在", "到這裡", "半小時"]
            try await analyzer.setContext(context)
            let (stream, input) = AsyncStream<AnalyzerInput>.makeStream()
            self.analyzer = analyzer
            self.input = input
            try await analyzer.start(inputSequence: stream)
            try Task.checkCancellation()
            try capture(into: input, format: format)
            state = .listening
            try await withTaskCancellationHandler {
                var done = ""
                for try await r in transcriber.results {
                    let s = String(r.text.characters)
                    if r.isFinal { done += s }
                    text = r.isFinal ? done : done + s
                }
            } onCancel: {
                Task { await analyzer.cancelAndFinishNow() }
            }
            state = .idle
        } catch {
            state = Task.isCancelled ? .idle : .unavailable("語音辨識中斷，請再試一次或直接輸入")
        }
        stopCapture()
        if let analyzer { await analyzer.cancelAndFinishNow() }
        analyzer = nil
        input = nil
    }

    /// 說完了：停止收音，等最後的辨識結果
    func finish() {
        guard state == .listening else { return }
        stopCapture()
        input?.finish()
        Task { [analyzer] in try? await analyzer?.finalizeAndFinishThroughEndOfInput() }
    }

    /// 來電、換耳機等中斷：系統已經把收音停掉時才算（剛開始收音時也可能收到通知）
    func interrupted() {
        guard let engine, !engine.isRunning else { return }
        finish()
    }

    // MARK: - 收音

    #if os(iOS)
    private func capture(into input: AsyncStream<AnalyzerInput>.Continuation, format: AVAudioFormat) throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement)
        try session.setActive(true)
        let engine = AVAudioEngine()
        self.engine = engine   // 先記下來，下面失敗時 stopCapture 才會釋放音訊
        let source = engine.inputNode.outputFormat(forBus: 0)
        guard source.sampleRate > 0, source.channelCount > 0,
              let feeder = AudioFeeder(from: source, to: format, output: input) else { throw CaptureError.noMicrophone }
        Self.tap(engine.inputNode, format: source, feeder: feeder)
        engine.prepare()
        try engine.start()
    }

    /// 收音的回呼在音訊執行緒上，不能屬於 MainActor
    private nonisolated static func tap(_ node: AVAudioInputNode, format: AVAudioFormat, feeder: AudioFeeder) {
        node.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, _ in feeder.feed(buffer) }
    }
    #else
    /// 只供在 Mac 上用音檔測試辨識流程
    var testSource: ((AsyncStream<AnalyzerInput>.Continuation, AVAudioFormat) -> Void)?
    private func capture(into input: AsyncStream<AnalyzerInput>.Continuation, format: AVAudioFormat) throws { testSource?(input, format) }
    #endif

    private enum CaptureError: Error { case noMicrophone }

    /// 停止收音並把音訊還給其他 App（可以重複呼叫）
    func stopCapture() {
        guard let engine else { return }
        self.engine = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }
}

/// 把麥克風的聲音轉成辨識需要的格式
final class AudioFeeder: @unchecked Sendable {   // 只在音訊執行緒上依序使用
    private let converter: AVAudioConverter
    private let format: AVAudioFormat
    private let output: AsyncStream<AnalyzerInput>.Continuation

    init?(from source: AVAudioFormat, to format: AVAudioFormat, output: AsyncStream<AnalyzerInput>.Continuation) {
        guard let c = AVAudioConverter(from: source, to: format) else { return nil }
        c.primeMethod = .none
        converter = c
        self.format = format
        self.output = output
    }

    func feed(_ buffer: AVAudioPCMBuffer) {
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate).rounded(.up)) + 16
        guard let out = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return }
        nonisolated(unsafe) var pending: AVAudioPCMBuffer? = buffer
        var error: NSError?
        converter.convert(to: out, error: &error) { _, status in
            defer { pending = nil }
            status.pointee = pending == nil ? .noDataNow : .haveData
            return pending
        }
        if error == nil, out.frameLength > 0 { output.yield(AnalyzerInput(buffer: out)) }
    }
}
