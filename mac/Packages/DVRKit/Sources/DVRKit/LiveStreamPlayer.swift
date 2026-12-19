import CoreMedia
import CoreVideo
import Foundation

/// 單一頻道即時播放器：MediaStream（WebSocket 或私有協定）→ SHFL → VideoToolbox → `onFrame`。
///
/// - 背景執行（解碼不在主執行緒）
/// - 斷線、10 秒無資料、Session 失效時自動重連（1→2→4…最多 15 秒）
/// - `stop()` 後關閉串流、釋放解碼器
public final class LiveStreamPlayer: @unchecked Sendable {
    public enum State: Sendable, Equatable {
        case connecting
        case playing
        case reconnecting(String)
        /// 有收到影像資料，但一直解不出畫面（不支援的編碼、或韌體把影像加密了）
        case undecodable(String)
        case stopped
    }

    public let channelId: String
    private let connection: DVRConnection
    private let lock = NSLock()
    private var task: Task<Void, Never>?
    private var current: MediaStream?
    private var _main: Bool
    private var lastFrameAt = ContinuousClock.now
    private var _audio = false
    /// 聲音輸出（G.711）
    public let audioPlayer = AudioPlayer()
    /// DVR 回報此頻道沒有聲音
    public var onAudioUnsupported: (@Sendable () -> Void)?

    /// 主串流被 DVR 拒絕（同時輸出的主串流已達上限），已自動改用子串流
    public var onMainStreamLimited: (@Sendable () -> Void)?

    /// 解碼後的畫面與擷取時間（在背景執行緒呼叫）
    public var onFrame: (@Sendable (CVPixelBuffer, Date) -> Void)?
    public var onState: (@Sendable (State) -> Void)?

    public init(connection: DVRConnection, channelId: String, mainStream: Bool) {
        self.connection = connection
        self.channelId = channelId
        self._main = mainStream
    }

    deinit { task?.cancel() }

    public var isMainStream: Bool { lock.withLock { _main } }

    public func start() {
        lock.withLock {
            guard task == nil else { return }
            task = Task.detached(priority: .userInitiated) { [weak self] in await self?.run() }
        }
    }

    public func stop() {
        let (t, s) = lock.withLock { () -> (Task<Void, Never>?, MediaStream?) in
            defer { task = nil; current = nil }
            return (task, current)
        }
        t?.cancel()
        audioPlayer.stop()
        if let s { Task { await s.close() } }
    }

    /// 切換主／子串流（關閉目前串流，迴圈會以新設定重開）
    public func setMainStream(_ main: Bool) {
        let s = lock.withLock { () -> MediaStream? in
            guard _main != main else { return nil }
            _main = main
            return current
        }
        if let s { Task { await s.close() } }
    }

    public var isAudioEnabled: Bool { lock.withLock { _audio } }

    /// 開關聲音。WebSocket：直接送開／關命令；私有協定：以新設定重開串流
    public func setAudio(_ on: Bool) {
        let s = lock.withLock { () -> MediaStream? in
            guard _audio != on else { return nil }
            _audio = on
            return current
        }
        if !on { audioPlayer.stop() }
        guard let s else { return }
        if let f = s.setAudio {
            Task { await f(on) }
        } else {
            Task { await s.close() }  // 私有協定：重開
        }
    }

    private func emit(_ s: State) { onState?(s) }

    /// 這次串流是否收到過任何影音資料
    private var gotData = false
    /// 部分 DVR 限制同時輸出的主串流路數（實測某台 16 路機種只給 12 路）：
    /// 超過時 preview/open 照樣回 success，但之後完全不送資料。正常主串流 1～2 秒內就有第一幀。
    static let mainNoDataTimeout: Duration = .seconds(5)

    private func run() async {
        var backoff: Double = 1
        var first = true
        while !Task.isCancelled {
            emit(first ? .connecting : .reconnecting("重新連線中"))
            first = false
            let main = isMainStream
            let audio = isAudioEnabled
            do {
                let ms = try await connection.openLive(channelId: channelId, mainStream: main, audio: audio)
                lock.withLock { current = ms; lastFrameAt = .now; gotData = false }
                if audio, let f = ms.setAudio { await f(true) }

                // 監看：10 秒沒有訊框就關閉重連（主串流從頭到尾沒有資料：5 秒）
                let watchdog = Task.detached { [weak self] in
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(1))
                        guard let self else { return }
                        let (last, got) = self.lock.withLock { (self.lastFrameAt, self.gotData) }
                        let limit: Duration = main && !got ? Self.mainNoDataTimeout : .seconds(10)
                        if ContinuousClock.now - last > limit {
                            await ms.close(); return
                        }
                    }
                }
                defer { watchdog.cancel() }

                let decoder = VideoDecoder()
                defer { decoder.invalidate() }
                var playing = false
                var firstVideoAt: ContinuousClock.Instant?
                var warned = false
                for try await payload in ms.frames {
                    if Task.isCancelled { break }
                    guard let frame = SHFLFrame.parse(payload) else { continue }
                    lock.withLock { lastFrameAt = .now; gotData = true }
                    if frame.isAudio {
                        if isAudioEnabled { audioPlayer.feed(frame.videoData, sampleRate: frame.audioSampleRate ?? 8000) }
                        continue
                    }
                    if isAudioEnabled, ms.audioUnsupported() { lock.withLock { _audio = false }; onAudioUnsupported?() }
                    let pts = CMTime(value: Int64(frame.fileTime / 10), timescale: 1_000_000)
                    if firstVideoAt == nil { firstVideoAt = .now }
                    if let out = try? decoder.decode(annexB: frame.videoData, pts: pts) {
                        if !playing { playing = true; backoff = 1; emit(.playing) }
                        onFrame?(out.pixelBuffer, frame.captureTime)
                    } else if !playing, !warned, let t = firstVideoAt, ContinuousClock.now - t > .seconds(10) {
                        // 持續有資料卻 10 秒都沒有畫面：告訴使用者不是網路問題（之後若解得出來會照常顯示）
                        warned = true
                        emit(.undecodable(Self.undecodableMessage))
                    }
                }
                await ms.close()
                if Task.isCancelled { break }
                if isMainStream != main || isAudioEnabled != audio { continue }  // 切換串流或聲音：立即重開
                if main, !lock.withLock({ gotData }) {
                    // 主串流被拒（名額已滿）：改用子串流，畫質較低但有畫面
                    lock.withLock { _main = false }
                    onMainStreamLimited?()
                    continue
                }
                throw NVMSError.transport("串流已結束")
            } catch {
                if Task.isCancelled { break }
                if DVRConnection.isSessionError(error) { try? await connection.relogin() }
                emit(.reconnecting(Self.describe(error)))
                try? await Task.sleep(for: .seconds(backoff))
                backoff = min(backoff * 2, 15)
            }
        }
        emit(.stopped)
    }

    public static let undecodableMessage = "有收到影像資料，但無法解碼（可能是這台 DVR 的編碼或加密方式尚未支援）"

    static func describe(_ e: Error) -> String {
        if let n = e as? NVMSError { return n.description }
        if let p = e as? TVTPrivateClient.ClientError { return p.description }
        return e.localizedDescription
    }
}
