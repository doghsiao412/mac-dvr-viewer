import DVRKit
import Foundation
import Observation
import QuartzCore

/// 一個 Live 格子的播放控制：綁定 View 生命週期（`.task` 開始、取消時停止）
@Observable
@MainActor
final class LiveTileController {
    enum Phase: Equatable {
        case idle, connecting, playing
        case reconnecting(String)
        /// 有資料但解不出畫面
        case undecodable(String)
    }

    let renderer = VideoRenderer()
    private(set) var phase: Phase = .idle
    private(set) var lastFrameTime: Date?
    private(set) var audioUnsupported = false
    /// 要求主串流，但目前顯示的是子串流（主串流暫時沒有資料，或是空頻道）；主串流恢復後會自動換回，並變回 false
    private(set) var mainStreamLimited = false
    /// 主串流曾經有畫面：之後中斷是網路或 DVR 一時不順，不是空頻道
    private(set) var mainStreamWorked = false
    /// 這次播放要求的是主串流
    private(set) var requestedMainStream = false
    private var player: LiveStreamPlayer?
    private var wantAudio = false
    private var volume: Float = 0.8
    var onAudioUnsupported: (() -> Void)?
    /// DVR 同時影像連線已達上限，且影像服務 Port 連不上
    var onLiveLimit: (() -> Void)?

    func setAudio(_ on: Bool) {
        wantAudio = on
        if on { audioUnsupported = false }
        player?.setAudio(on)
    }

    func setVolume(_ v: Double) {
        volume = Float(v)
        player?.audioPlayer.volume = volume
    }

    /// 執行直到所屬 Task 被取消（View 消失或頻道改變）
    func run(connection: DVRConnection, channelID: String, mainStream: Bool) async {
        let mine = Source(connection: connection, channelID: channelID, mainStream: mainStream)
        source = mine
        mainStreamWorked = false
        renderer.clear()
        play(mine)
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(3600))
        }
        // 新的一次已經開始時，不要動到它的狀態
        guard source === mine else { return }
        source = nil
        stopPlayer()
        phase = .idle
    }

    /// 重新整理：關掉目前的串流重新連線，並重新從要求的串流（主串流）開始。新畫面出來前保留最後的影像
    func reload() {
        guard let mine = source else { return }
        stopPlayer()
        phase = .connecting
        Task {
            // 先讓舊的連線關閉：DVR 同時能開的影像連線有限
            try? await Task.sleep(for: .milliseconds(300))
            guard source === mine, player == nil else { return }
            play(mine)
        }
    }

    private final class Source {
        let connection: DVRConnection, channelID: String, mainStream: Bool
        init(connection: DVRConnection, channelID: String, mainStream: Bool) {
            self.connection = connection; self.channelID = channelID; self.mainStream = mainStream
        }
    }

    private var source: Source?
    private var current: RunToken?

    private func stopPlayer() {
        current?.active = false
        current = nil
        player?.stop()
        player = nil
    }

    private func play(_ s: Source) {
        // 切換頻道／頁面時，舊的播放器會在背景慢慢結束；它的回報（尤其是最後的「已停止」）
        // 可能晚於新播放器的「播放中」。用 token 只接受這一次的回報，避免畫面一直轉圈。
        stopPlayer()
        let token = RunToken()
        current = token
        mainStreamLimited = false
        requestedMainStream = s.mainStream
        let p = LiveStreamPlayer(connection: s.connection, channelId: s.channelID, mainStream: s.mainStream)
        let r = renderer
        // 時間顯示只需約每秒更新數次：在解碼執行緒節流，不要每幀都切到主執行緒
        let gate = UpdateGate(interval: 0.25)
        p.onFrame = { [weak self] pb, t in
            guard token.active else { return }
            r.enqueue(pb, time: t)
            if gate.pass() { Task { @MainActor [weak self] in if token.active { self?.lastFrameTime = t } } }
        }
        p.onState = { [weak self] s in
            Task { @MainActor [weak self] in
                guard let self, token.active else { return }
                switch s {
                case .connecting: self.phase = .connecting
                case .playing:
                    self.phase = .playing
                    if self.requestedMainStream, !self.mainStreamLimited { self.mainStreamWorked = true }
                case .reconnecting(let why):
                    self.phase = .reconnecting(why)
                    if why.contains(DVRConnection.liveLimitMessage) { self.onLiveLimit?() }
                case .undecodable(let why): self.phase = .undecodable(why)
                case .stopped: self.phase = .idle
                }
            }
        }
        p.onMainStreamLimited = { [weak self] limited in
            Task { @MainActor [weak self] in
                guard let self, token.active else { return }
                self.mainStreamLimited = limited
            }
        }
        p.onAudioUnsupported = { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, token.active else { return }
                self.audioUnsupported = true
                self.onAudioUnsupported?()
            }
        }
        p.audioPlayer.volume = volume
        player = p
        if wantAudio { p.setAudio(true) }
        p.start()
    }
}

/// 回放控制
@Observable
@MainActor
final class PlaybackController {
    enum Phase: Equatable {
        case idle, loading, playing, paused, ended
        case failed(String)
    }

    #if DEBUG
    /// 測試用：所有播放器總共重新開過幾次串流
    static var starts = 0
    #endif
    let renderer = VideoRenderer()
    private(set) var phase: Phase = .idle
    private(set) var currentTime: Date?
    private(set) var speed: Double = 1
    private var player: PlaybackStreamPlayer?
    private(set) var audioOn = false
    private var volume: Float = 0.8

    func setAudio(_ on: Bool) {
        audioOn = on
        player?.setAudio(on)
    }

    func setVolume(_ v: Double) {
        volume = Float(v)
        player?.audioPlayer.volume = volume
    }
    private var key: String?
    /// 多路同步回放的共用時鐘（單路時為 nil）
    var clock: PlaybackClock?

    var isPaused: Bool { phase == .paused }
    var isActive: Bool { player != nil }
    /// 多路同步時正在等的影格時間
    var waitingFor: Date? { player?.waitingFor }

    func open(connection: DVRConnection, channelID: String, mainStream: Bool, at date: Date) {
        let k = "\(ObjectIdentifier(connection))|\(channelID)|\(mainStream)|\(clock.map { "\(ObjectIdentifier($0))" } ?? "-")"
        if key != k || player == nil {
            #if DEBUG
            Self.starts += 1
            #endif
            player?.stop()
            let p = PlaybackStreamPlayer(connection: connection, channelId: channelID, mainStream: mainStream)
            p.clock = clock
            let r = renderer
            p.onFrame = { pb, t in r.enqueue(pb, time: t) }
            // 目前時間每秒更新約 10 次即可（每幀更新會讓整個回放畫面重繪）
            let gate = UpdateGate(interval: 0.1)
            // 只接受目前這個播放器的回報（舊播放器結束時的「已停止」可能晚到）
            p.onTime = { [weak self, weak p] t in
                if gate.pass() { Task { @MainActor [weak self, weak p] in if let self, let p, self.player === p { self.currentTime = t } } }
            }
            p.onState = { [weak self, weak p] s in
                Task { @MainActor [weak self, weak p] in
                    guard let self, let p, self.player === p else { return }
                    switch s {
                    case .loading: self.phase = .loading
                    case .playing: self.phase = .playing
                    case .paused: self.phase = .paused
                    case .ended: self.phase = .ended
                    case .failed(let e): self.phase = .failed(e)
                    case .stopped: self.phase = .idle
                    }
                }
            }
            p.setSpeed(speed)
            p.audioPlayer.volume = volume
            p.setAudio(audioOn)
            player = p
            key = k
            renderer.clear()
        }
        currentTime = date
        player?.play(from: date)
    }

    func seek(to date: Date) {
        currentTime = date
        player?.play(from: date)
    }

    func togglePause() {
        guard let p = player else { return }
        if p.isPaused { p.resume() } else { p.pause() }
    }

    func step() { player?.stepFrame() }

    func setSpeed(_ s: Double) {
        speed = s
        player?.setSpeed(s)
    }

    func skip(_ seconds: TimeInterval) {
        guard let t = currentTime else { return }
        seek(to: t.addingTimeInterval(seconds))
    }

    func stop() {
        player?.stop()
        player = nil
        key = nil
        phase = .idle
    }
}

/// 一次播放的有效旗標（跨執行緒讀取）
final class RunToken: @unchecked Sendable {
    private let lock = NSLock()
    private var _active = true
    var active: Bool {
        get { lock.withLock { _active } }
        set { lock.withLock { _active = newValue } }
    }
}

/// 跨執行緒的更新節流：距離上次放行超過 interval 秒才回傳 true
final class UpdateGate: @unchecked Sendable {
    private let lock = NSLock()
    private let interval: CFTimeInterval
    private var last: CFTimeInterval = 0
    init(interval: CFTimeInterval) { self.interval = interval }
    func pass() -> Bool {
        let now = CACurrentMediaTime()
        return lock.withLock {
            if now - last < interval { return false }
            last = now
            return true
        }
    }
}

/// 多路同步回放：最多 `maxTiles` 格共用一個時鐘與一條時間軸。
/// 對外介面與 PlaybackController 相同；顯示狀態、聲音、截圖以「選取的格子」為準。
@Observable
@MainActor
final class MultiPlaybackController {
    static let maxTiles = 6
    private(set) var subs = (0..<MultiPlaybackController.maxTiles).map { _ in PlaybackController() }
    private let clock = PlaybackClock()
    private(set) var focus = 0
    private var sources: [(conn: DVRConnection, channelID: String)?] = []
    private var mainStream = true

    private var focused: PlaybackController { subs[focus] }
    private var active: [PlaybackController] { subs.indices.filter { sources.indices.contains($0) && sources[$0] != nil }.map { subs[$0] } }

    var renderer: VideoRenderer { focused.renderer }
    /// 多路時只要有一支在播就算播放中：選取的那支可能沒有錄影、已經播完
    var phase: PlaybackController.Phase {
        let all = active.map(\.phase)
        guard all.count > 1 else { return focused.phase }
        return [.playing, .paused, .loading].first { all.contains($0) } ?? focused.phase
    }
    var currentTime: Date? { sharedTime ?? focused.currentTime ?? active.lazy.compactMap(\.currentTime).first }
    var isPaused: Bool { phase == .paused }
    var isActive: Bool { subs.contains(where: \.isActive) }
    var speed: Double { focused.speed }
    var audioOn: Bool { focused.audioOn }

    /// 選取的那支現在沒有錄影、時間停住了：改用其他支播到的時間
    private var sharedTime: Date?
    @ObservationIgnored private var follower: Task<Void, Never>?
    @ObservationIgnored private var opened = ContinuousClock.now

    /// 開始或跳轉：sources 依格子順序（nil＝空格）；超過 1 格時共用時鐘。暫停中跳轉仍停在暫停，顯示新位置的畫面
    func open(_ sources: [(conn: DVRConnection, channelID: String)?], focus: Int, mainStream: Bool, at date: Date) {
        let paused = isPaused
        self.sources = padded(sources)
        self.mainStream = mainStream
        setFocus(focus)
        let multi = sources.compactMap { $0 }.count > 1
        clock.reset(to: date)
        clock.setSpeed(focused.speed)
        clock.resume()
        for (i, c) in subs.enumerated() {
            guard sources.indices.contains(i), let src = sources[i] else { c.stop(); continue }
            c.clock = multi ? clock : nil
            c.setSpeed(speed)
            c.open(connection: src.conn, channelID: src.channelID, mainStream: mainStream, at: date)
            if paused { c.step() }   // 剛加進來的那支也要停住
        }
        sharedTime = hasSource(self.focus) ? nil : date
        opened = .now
        follower?.cancel()
        follower = multi ? Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled, let self else { return }
                self.follow()
            }
        } : nil
    }

    /// 正在播的就是這幾支（順序也相同）
    func isPlaying(_ new: [(conn: DVRConnection, channelID: String)?]) -> Bool {
        let new = padded(new)
        return isActive && sources.count == new.count && new.indices.allSatisfy { same(new[$0], sources[$0]) }
    }

    /// 來源可能比格子少，補成一樣長再比
    private func padded(_ s: [(conn: DVRConnection, channelID: String)?]) -> [(conn: DVRConnection, channelID: String)?] {
        s + Array(repeating: nil, count: max(0, subs.count - s.count))
    }

    private func same(_ a: (conn: DVRConnection, channelID: String)?, _ b: (conn: DVRConnection, channelID: String)?) -> Bool {
        if let a, let b { a.conn === b.conn && a.channelID == b.channelID } else { a == nil && b == nil }
    }

    private func hasSource(_ i: Int) -> Bool { sources.indices.contains(i) && sources[i] != nil }

    /// 多路播放中定時檢查：時間跟著有錄影的那幾支走；全部都沒有錄影的空檔直接跳過（和單路一樣不用等）
    private func follow() {
        let list = active
        guard list.count > 1, !isPaused else { return }
        let slack = 2 * max(speed, 1)
        guard let latest = list.compactMap(\.currentTime).max() else { return }
        let behind = !hasSource(focus) || (focused.currentTime.map { latest.timeIntervalSince($0) > slack } ?? true)
        if behind { if sharedTime != latest { sharedTime = latest } } else if sharedTime != nil { sharedTime = nil }

        let running = list.filter { [.loading, .playing].contains($0.phase) }
        let waiting = running.compactMap(\.waitingFor)
        guard let next = waiting.min() else {
            // 影像送得比播放慢：時鐘不要一直往前跑，否則之後每一格都算遲到，會忽快忽慢
            if let now = clock.now, now.timeIntervalSince(latest) > slack, running.contains(where: { $0.phase == .playing }) { clock.jump(to: latest) }
            return
        }
        // 還有幾支沒送影像過來時先等，最多 6 秒
        guard waiting.count == running.count || (clock.now == nil && ContinuousClock.now - opened > .seconds(6)) else { return }
        guard let now = clock.now else { clock.jump(to: next); return }
        if next.timeIntervalSince(now) > 5 * max(speed, 1) { clock.jump(to: next) }
    }

    /// 播放中加入、換掉或移除幾支攝影機：沒變的那幾支繼續播，不必全部重新載入。
    /// 沒辦法只換一部分時（暫停中要加入、只剩一支、全部都不同）不動，回傳 false
    func update(_ new: [(conn: DVRConnection, channelID: String)?]) -> Bool {
        let sources = padded(sources), new = padded(new)
        guard new.compactMap({ $0 }).count > 1, sources.compactMap({ $0 }).count > 1 else { return false }
        let changed = new.indices.filter { !same(new[$0], sources[$0]) }
        let now = clock.now ?? .distantPast
        if changed.contains(where: { new[$0] != nil }) {   // 只是移除時不用管時鐘
            guard !clock.isPaused, !isPaused, clock.now != nil,
                  new.indices.contains(where: { new[$0] != nil && !changed.contains($0) && subs[$0].phase == .playing }) else { return false }
        }
        for i in changed {
            guard let src = new[i] else { subs[i].stop(); continue }
            subs[i].clock = clock
            subs[i].setSpeed(speed)
            subs[i].open(connection: src.conn, channelID: src.channelID, mainStream: mainStream, at: now)
        }
        self.sources = new
        return true
    }

    /// 換選取的格子：聲音跟著移過去，不重新播放
    func setFocus(_ i: Int) {
        guard subs.indices.contains(i), i != focus else { return }
        let audio = focused.audioOn
        if audio { focused.setAudio(false) }
        focus = i
        if audio { focused.setAudio(true) }
    }

    /// 兩格對調：播放器跟著攝影機走，影像不必等重新載入；選取也跟著原本那支
    func swap(_ i: Int, _ j: Int) {
        guard i != j, subs.indices.contains(i), subs.indices.contains(j) else { return }
        subs.swapAt(i, j)
        if sources.indices.contains(i), sources.indices.contains(j) { sources.swapAt(i, j) }
        if focus == i { focus = j } else if focus == j { focus = i }
    }

    func togglePause() {
        if isPaused {
            clock.resume()
            active.filter(\.isPaused).forEach { $0.togglePause() }
        } else {
            clock.pause()
            // 已經播完或失敗的那幾支不動
            active.filter { [.loading, .playing].contains($0.phase) }.forEach { $0.togglePause() }
        }
    }

    func setSpeed(_ s: Double) {
        clock.setSpeed(s)
        subs.forEach { $0.setSpeed(s) }
    }

    func skip(_ seconds: TimeInterval) {
        guard let t = currentTime else { return }
        open(sources, focus: focus, mainStream: mainStream, at: t.addingTimeInterval(seconds))
    }

    func step() { active.forEach { $0.step() } }
    func setAudio(_ on: Bool) { focused.setAudio(on) }
    func setVolume(_ v: Double) { subs.forEach { $0.setVolume(v) } }

    func stop() {
        follower?.cancel()
        subs.forEach { $0.stop() }
        sources = []
    }
}
