import CoreMedia
import CoreVideo
import Foundation

/// 單一頻道即時播放器：MediaStream（WebSocket 或私有協定）→ SHFL → VideoToolbox → `onFrame`。
///
/// - 背景執行（解碼不在主執行緒）
/// - 斷線、10 秒無資料、10 秒沒有新畫面（有資料但解不出來）、Session 失效時自動重連（1→2→4…最多 15 秒）
/// - 主串流暫時沒有資料時先用子串流，並定期在背景試主串流，有畫面了就無縫換回去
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
    private let open: Opener
    private let relogin: @Sendable () async -> Void
    private let timing: Timing
    private let lock = NSLock()
    private var task: Task<Void, Never>?
    private var current: MediaStream?
    /// 目前開啟的是主串流
    private var _main: Bool
    /// 呼叫端要求的是主串流（`_main` 為 false 時表示暫時改用子串流）
    private var wantsMain: Bool
    /// 每次重開串流加一：背景試開的主串流只能交給當時那一次
    private var session = 0
    /// 背景試開成功的主串流，連同已收到的關鍵幀，交給下一次播放接手
    private var handoff: Prepared?
    /// 主串流的畫面大小（曾經播放過才知道）
    private var mainSize: CMVideoDimensions?
    private var reportedLimited = false
    private var lastFrameAt = ContinuousClock.now
    private var _audio = false
    /// 聲音輸出（G.711）
    public let audioPlayer = AudioPlayer()
    /// DVR 回報此頻道沒有聲音
    public var onAudioUnsupported: (@Sendable () -> Void)?

    /// 要求主串流，但目前顯示的是子串流（true：主串流沒有資料，暫時改用；false：已回到主串流）
    public var onMainStreamLimited: (@Sendable (Bool) -> Void)?

    /// 解碼後的畫面與擷取時間（在背景執行緒呼叫）
    public var onFrame: (@Sendable (CVPixelBuffer, Date) -> Void)?
    public var onState: (@Sendable (State) -> Void)?

    typealias Opener = @Sendable (_ mainStream: Bool, _ audio: Bool) async throws -> MediaStream

    private struct Prepared { let stream: MediaStream; let keyframe: Data }

    struct Timing: Sendable {
        /// 沒接攝影機的類比空頻道只有子串流（黑畫面＋OSD）：主串流 preview/open 照樣回 success，
        /// 但完全不送資料。正常主串流 1～2 秒內就有第一幀。
        var mainNoData: Duration = .seconds(5)
        /// 改用子串流後，隔多久在背景試一次主串流；每次失敗加倍
        var retryFirst: Duration = .seconds(15)
        /// 加倍的上限：主串流曾經有畫面（確定有攝影機）
        var retryMaxKnown: Duration = .seconds(60)
        /// 加倍的上限：從來沒有畫面，可能是空頻道
        var retryMaxUnknown: Duration = .seconds(300)
        /// 主串流穩定播放這麼久，間隔就從頭算起（網路時好時壞時，不要一直來回切換）
        var stable: Duration = .seconds(60)
    }

    public convenience init(connection: DVRConnection, channelId: String, mainStream: Bool) {
        self.init(channelId: channelId, mainStream: mainStream,
                  open: { try await connection.openLive(channelId: channelId, mainStream: $0, audio: $1) },
                  relogin: { _ = try? await connection.relogin() })
    }

    init(channelId: String, mainStream: Bool, timing: Timing = Timing(),
         open: @escaping Opener, relogin: @escaping @Sendable () async -> Void = {}) {
        self.channelId = channelId
        self._main = mainStream
        self.wantsMain = mainStream
        self.timing = timing
        self.open = open
        self.relogin = relogin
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
        let (t, s, h) = lock.withLock { () -> (Task<Void, Never>?, MediaStream?, MediaStream?) in
            defer { task = nil; current = nil; handoff = nil }
            return (task, current, handoff?.stream)
        }
        t?.cancel()
        audioPlayer.stop()
        if let s { Task { await s.close() } }
        if let h { Task { await h.close() } }
    }

    /// 切換主／子串流（關閉目前串流，迴圈會以新設定重開）
    public func setMainStream(_ main: Bool) {
        let s = lock.withLock { () -> MediaStream? in
            wantsMain = main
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
    /// 這次串流最後一次解出畫面的時間（還沒有畫面時為 nil）
    private var lastPictureAt: ContinuousClock.Instant?
    /// 已經在播放、資料也還在來，卻這麼久沒有新畫面（例如解碼器失效、只剩聲音）：重開串流。
    /// 不重開的話，畫面會一直停在舊影像，看起來卻像正常的即時影像
    static let pictureStallTimeout: Duration = .seconds(10)

    /// 目前顯示的是不是「暫時改用的子串流」（只在改變時通知）
    private func report(limited: Bool) {
        let changed = lock.withLock { () -> Bool in
            defer { reportedLimited = limited }
            return reportedLimited != limited
        }
        if changed { onMainStreamLimited?(limited) }
    }

    private func run() async {
        var backoff: Double = 1
        var first = true
        var retryDelay = timing.retryFirst
        while !Task.isCancelled {
            let (main, id, prepared) = lock.withLock { () -> (Bool, Int, Prepared?) in
                session += 1
                defer { handoff = nil }
                return (_main, session, handoff)
            }
            // 接手背景試開成功的主串流時，畫面不中斷，不必顯示重新連線
            if prepared == nil || !main { emit(first ? .connecting : .reconnecting("重新連線中")) }
            first = false
            let audio = isAudioEnabled
            do {
                let ms: MediaStream
                if let prepared, main {
                    ms = prepared.stream
                } else {
                    if let prepared { await prepared.stream.close() }   // 剛好又被改成子串流
                    ms = try await open(main, audio)
                }
                lock.withLock { current = ms; lastFrameAt = .now; gotData = false; lastPictureAt = nil }
                if Task.isCancelled { await ms.close(); break }   // 開啟期間已經停止
                if audio, let f = ms.setAudio { await f(true) }

                // 監看：10 秒沒有訊框就關閉重連（主串流從頭到尾沒有資料：5 秒）
                let watchdog = Task.detached { [weak self] in
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(1))
                        guard let self else { return }
                        let (last, got, picture) = self.lock.withLock { (self.lastFrameAt, self.gotData, self.lastPictureAt) }
                        let limit: Duration = main && !got ? self.timing.mainNoData : .seconds(10)
                        let stalled = picture.map { ContinuousClock.now - $0 > Self.pictureStallTimeout } ?? false
                        if stalled || ContinuousClock.now - last > limit {
                            await ms.close(); return
                        }
                    }
                }
                defer { watchdog.cancel() }

                // 暫時改用子串流：在背景試主串流
                var recovery: Task<Void, Never>?
                if !main, lock.withLock({ wantsMain }) {
                    let first = retryDelay
                    let limit = lock.withLock { mainSize } != nil ? timing.retryMaxKnown : timing.retryMaxUnknown
                    retryDelay = min(first * 2, limit)
                    recovery = Task.detached { [weak self] in
                        var wait = first
                        while true {
                            try? await Task.sleep(for: wait)
                            guard !Task.isCancelled, let self else { return }
                            if await self.tryMainStream(session: id) { return }
                            wait = min(wait * 2, limit)
                        }
                    }
                }
                defer { recovery?.cancel() }

                let decoder = VideoDecoder()
                defer { decoder.invalidate() }
                var playing = false
                var firstPictureAt: ContinuousClock.Instant?
                var firstVideoAt: ContinuousClock.Instant?
                var warned = false
                func handle(_ payload: Data) {
                    guard let frame = SHFLFrame.parse(payload) else { return }
                    lock.withLock { lastFrameAt = .now; gotData = true }
                    if frame.isAudio {
                        if isAudioEnabled { audioPlayer.feed(frame.videoData, sampleRate: frame.audioSampleRate ?? 8000) }
                        return
                    }
                    if isAudioEnabled, ms.audioUnsupported() { lock.withLock { _audio = false }; onAudioUnsupported?() }
                    let pts = CMTime(value: Int64(frame.fileTime / 10), timescale: 1_000_000)
                    if firstVideoAt == nil { firstVideoAt = .now }
                    if let out = try? decoder.decode(annexB: frame.videoData, pts: pts) {
                        if !playing { playing = true; backoff = 1; firstPictureAt = .now; emit(.playing) }
                        report(limited: showsSubstitute(opened: main, frame: frame, size: decoder.dimensions))
                        lock.withLock { lastPictureAt = .now }
                        onFrame?(out.pixelBuffer, frame.captureTime)
                    } else if !playing, !warned, let t = firstVideoAt, ContinuousClock.now - t > .seconds(10) {
                        // 持續有資料卻 10 秒都沒有畫面：告訴使用者不是網路問題（之後若解得出來會照常顯示）
                        warned = true
                        emit(.undecodable(Self.undecodableMessage))
                    }
                }
                defer {
                    // 主串流穩定播放過：下次再中斷時，從最短的間隔開始試
                    if main, let t = firstPictureAt, ContinuousClock.now - t > timing.stable { retryDelay = timing.retryFirst }
                }
                if let prepared, main { handle(prepared.keyframe) }
                for try await payload in ms.frames {
                    if Task.isCancelled { break }
                    handle(payload)
                }
                await ms.close()
                if Task.isCancelled { break }
                if isMainStream != main || isAudioEnabled != audio { continue }  // 切換串流或聲音：立即重開
                if main, !lock.withLock({ gotData }) {
                    // 主串流沒有資料（空頻道，或網路一時不順）：先用子串流，畫質較低但有畫面；之後在背景試主串流
                    lock.withLock { _main = false }
                    report(limited: true)
                    continue
                }
                throw NVMSError.transport("串流已結束")
            } catch {
                if Task.isCancelled { break }
                if DVRConnection.isSessionError(error) { await relogin() }
                emit(.reconnecting(Self.describe(error)))
                try? await Task.sleep(for: .seconds(backoff))
                backoff = min(backoff * 2, 15)
            }
        }
        emit(.stopped)
    }

    /// 要求主串流，但畫面其實是子串流。以實際收到的畫面為準：開的是子串流，DVR 卻送來主串流時不算
    private func showsSubstitute(opened main: Bool, frame: SHFLFrame, size: CMVideoDimensions?) -> Bool {
        lock.withLock {
            guard !main else { mainSize = size; return false }
            guard wantsMain else { return false }
            if frame.kind == 1 { return false }   // 私有協定：1 主、2 子
            if let size, let mainSize, size.width == mainSize.width, size.height == mainSize.height { return false }
            return true
        }
    }

    /// 子串流繼續播放，另外開一條主串流；收到關鍵幀才換過去。回傳 true 表示不必再試（已經換過去，或這次播放已結束）
    private func tryMainStream(session id: Int) async -> Bool {
        let ms: MediaStream
        do { ms = try await open(true, false) } catch {
            // 開不了第二條（例如 DVR 的影像連線已滿）：關掉子串流，原地改試主串流；仍沒有資料時會再回到子串流
            let sub = lock.withLock { () -> MediaStream? in
                guard !Task.isCancelled, task != nil, session == id, wantsMain else { return nil }
                _main = true
                return current
            }
            await sub?.close()
            return sub != nil
        }
        let gotAny = FlagBox()
        let timing = timing
        let timeout = Task.detached {
            try? await Task.sleep(for: timing.mainNoData)
            // 有資料、只是關鍵幀還沒到（主串流幀率低的 DVR）：再多等一下
            if !Task.isCancelled, gotAny.value { try? await Task.sleep(for: timing.mainNoData * 2) }
            if !Task.isCancelled { await ms.close() }
        }
        defer { timeout.cancel() }
        var keyframe: Data?
        do {
            for try await payload in ms.frames {
                gotAny.set()
                if let f = SHFLFrame.parse(payload), !f.isAudio, f.isKeyframe { keyframe = payload; break }
            }
        } catch {}
        let (taken, sub) = lock.withLock { () -> (Bool, MediaStream?) in
            guard let keyframe, !Task.isCancelled, task != nil, session == id, wantsMain, !_main else { return (false, nil) }
            _main = true
            handoff = Prepared(stream: ms, keyframe: keyframe)
            return (true, current)
        }
        guard taken else { await ms.close(); return Task.isCancelled }
        await sub?.close()   // 播放迴圈結束子串流後，接手剛開好的主串流
        return true
    }

    public static let undecodableMessage = "有收到影像資料，但無法解碼（可能是這台 DVR 的編碼或加密方式尚未支援）"

    static func describe(_ e: Error) -> String {
        if let n = e as? NVMSError { return n.description }
        if let p = e as? TVTPrivateClient.ClientError { return p.description }
        return e.localizedDescription
    }
}
