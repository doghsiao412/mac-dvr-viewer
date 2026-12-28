import Foundation

/// 單台 DVR 的連線管理（ConnectionManager）。
///
/// - 登入只會同時進行一次（多個播放器同時要求 Session 時共用同一次登入）
/// - Session 失效（536871011 / 536870934）時自動重新登入並重試一次
/// - 密碼不保存在記憶體中，每次登入時由 `passwordProvider` 從 Keychain 取得
public actor DVRConnection {
    public nonisolated let host: String
    public nonisolated let port: Int
    public nonisolated let username: String
    /// TVT 私有協定（SERVICE）連接埠：韌體不支援 WebSocket、或超過 WebSocket 上限時使用
    public private(set) var servicePort: Int
    /// 登入後改用 DVR 自己設定的影像服務 Port（使用者未自訂時）
    private let autoDetectServicePort: Bool
    /// DVR 自己設定的影像服務 Port（`queryUPnPCfg`；登入後取得，查不到為 nil）
    public private(set) var detectedServicePort: Int?
    private let passwordProvider: @Sendable () throws -> String
    private var privateClient: TVTPrivateClient?
    private var privateConnectTask: Task<TVTPrivateClient, Error>?
    /// 強制使用私有協定（測試用）
    public var forcePrivateProtocol = false

    private var client: NVMSClient
    private var loginTask: Task<String, Error>?
    public private(set) var channels: [DVRChannel] = []
    public private(set) var info: DeviceInfo?
    /// DVR 自己設定的時區（`queryTimeCfg`）。錄影清單、有錄影的日期是 DVR 當地時間，以此換算；
    /// 讀不到（舊韌體、帳號沒權限）時為 nil，退回裝置時區
    public private(set) var timeZone: DVRTimeZone?

    /// 換算 DVR 當地時間用的時區：讀到 DVR 設定就用它，否則用裝置時區
    public var effectiveTimeZone: DVRTimeZone { timeZone ?? DVRTimeZone.device }
    /// DVR 韌體是否支援 WebSocket 影像串流（較舊的 NVMS-9000 韌體只支援瀏覽器外掛／私有協定）
    public private(set) var supportsWebStreaming: Bool?

    public struct DeviceInfo: Sendable, Equatable {
        public let name: String
        public let model: String
        public let firmware: String
        public let analogChannels: Int
        public let ipChannels: Int
    }

    /// 錄影區段（時間已換算成 Date）
    public struct RecordRange: Sendable, Hashable {
        public let type: String
        public let start: Date
        public let end: Date

        public init(type: String, start: Date, end: Date) {
            self.type = type
            self.start = start
            self.end = end
        }

        /// 幾支攝影機的錄影範圍合成一條時間軸：同一種錄影重疊或相接的併成一段，依開始時間排序
        public static func merged(_ lists: [[RecordRange]]) -> [RecordRange] {
            var out: [RecordRange] = []
            for (type, group) in Dictionary(grouping: lists.joined(), by: \.type) {
                var current: RecordRange?
                for r in group.sorted(by: { $0.start < $1.start }) {
                    if let c = current, r.start <= c.end.addingTimeInterval(1) {
                        current = RecordRange(type: type, start: c.start, end: max(c.end, r.end))
                    } else {
                        if let current { out.append(current) }
                        current = r
                    }
                }
                if let current { out.append(current) }
            }
            // 同時開始時長的先畫，短的（事件）才不會被蓋住
            return out.sorted { ($0.start, $1.end) < ($1.start, $0.end) }
        }
    }

    public init(host: String, port: Int, username: String, servicePort: Int = 6036,
                autoDetectServicePort: Bool = false,
                passwordProvider: @escaping @Sendable () throws -> String) {
        self.host = host
        self.port = port
        self.username = username
        self.servicePort = servicePort
        self.autoDetectServicePort = autoDetectServicePort
        self.passwordProvider = passwordProvider
        self.client = NVMSClient(host: host, port: port)
    }

    static let sessionErrors: Set<Int> = [536_871_011, 536_870_934]
    /// 「沒有錄影資料」：較舊韌體在當天無錄影時回傳錯誤而非空清單（536870942）
    static let noRecordErrors: Set<Int> = [536_870_942, 513]

    public static func isSessionError(_ e: Error) -> Bool {
        if case NVMSError.device(_, let code) = e { return sessionErrors.contains(code) }
        return false
    }

    /// 取得有效的 sessionId（必要時登入）
    public func sessionId() async throws -> String {
        if let sid = await client.sessionId { return sid }
        return try await login()
    }

    /// 帳號或密碼被 DVR 拒絕：這條連線不再送登入（每送一次就消耗一次嘗試次數，DVR 預設 5 次鎖帳號）。
    /// 使用者重新輸入密碼或手動重新連線時，App 會建立新的連線物件。
    public private(set) var credentialsRejected: NVMSError?
    /// 其他登入失敗（例如帳號已被鎖定）：到此時間前不再嘗試
    private var loginRetryAfter: (until: Date, error: Error)?

    private func login() async throws -> String {
        if let t = loginTask { return try await t.value }
        if let e = credentialsRejected { throw e }
        if let r = loginRetryAfter, r.until > Date() { throw r.error }
        let client = self.client
        let user = username
        let provider = passwordProvider
        let t = Task<String, Error> {
            let pw = try provider()
            _ = try await client.login(user: user, password: pw)
            guard let sid = await client.sessionId else { throw NVMSError.badXML("無 sessionId") }
            return sid
        }
        loginTask = t
        defer { loginTask = nil }
        do {
            let sid = try await t.value
            loginRetryAfter = nil
            return sid
        } catch let e as NVMSError {
            if e.isWrongCredentials {
                credentialsRejected = e
            } else if case .loginFailed = e {
                loginRetryAfter = (Date().addingTimeInterval(600), e)
            }
            throw e
        }
    }

    /// Session 可能失效時呼叫（串流收到 Session 錯誤）：用一個查詢確認，真的失效才重新登入。
    /// 多個畫面常同時發現失效；直接各自重登的話，後到的會把連線物件換成還沒登入的新物件，
    /// 並在 DVR 上多留一個 Session。
    public func relogin() async throws {
        if let t = loginTask { _ = try await t.value; return }
        _ = try await withSession { try await $0.onlineChannelIds() }
    }

    /// 以新的連線物件重新登入；`used` 是發現失效時用的那個物件，已經被別的呼叫換掉就不再重登
    private func relogin(replacing used: NVMSClient) async throws {
        if let t = loginTask { _ = try await t.value; return }
        guard client === used else { return }
        client = NVMSClient(host: host, port: port)
        _ = try await login()
    }

    /// 執行查詢；Session 失效時重新登入並重試一次
    private func withSession<T: Sendable>(_ op: @Sendable (NVMSClient) async throws -> T) async throws -> T {
        _ = try await sessionId()
        let used = client
        do {
            return try await op(used)
        } catch where Self.isSessionError(error) {
            try await relogin(replacing: used)
            return try await op(client)
        }
    }

    /// 登入並載入設備資訊與頻道
    @discardableResult
    public func connect() async throws -> [DVRChannel] {
        _ = try await sessionId()
        let caps = try await withSession { try await $0.systemCaps() }
        let basic = (try? await withSession { try await $0.basicConfig() }) ?? [:]
        serialNumber = basic["sn"].flatMap { $0.isEmpty ? nil : $0 }
        info = DeviceInfo(
            name: basic["name"] ?? host,
            model: basic["TVTProductModel"] ?? basic["productModel"] ?? "",
            firmware: basic["softwareVersion"] ?? "",
            analogChannels: Int(caps["analogChlCount"] ?? "") ?? 0,
            ipChannels: Int(caps["ipChlMaxCount"] ?? "") ?? 0)
        channels = try await withSession { try await $0.channels() }
        if let tz = try? await withSession({ try await $0.timeZoneSetting() }) { timeZone = tz }
        if detectedServicePort == nil {
            detectedServicePort = try? await withSession { try await $0.servicePortSetting() }
            // 尚未建立私有協定連線前才切換，避免中途換 Port
            if autoDetectServicePort, let d = detectedServicePort, privateClient == nil, privateConnectTask == nil {
                servicePort = d
            }
        }
        // 韌體類型不會變：已知就不再偵測。DVR 忙碌（多路串流）時網頁回應可能逾時，
        // 不能把已知結果覆蓋成「未知」，否則所有畫面會停下來等待。
        if supportsWebStreaming == nil {
            for attempt in 0..<3 where supportsWebStreaming == nil {
                if attempt > 0 { try? await Task.sleep(for: .seconds(2)) }
                supportsWebStreaming = await Self.probeWebStreaming(host: host, port: port)
            }
        }
        return channels
    }

    /// 以 DVR 網頁是否提供 `js/lib/websocket.cmd.js` 判斷（2019 版韌體為 404，2021 版為 200）
    /// 再偵測一次韌體類型（先前逾時、仍未知時使用）
    @discardableResult
    public func reprobeWebStreamingIfNeeded() async -> Bool? {
        if supportsWebStreaming == nil { supportsWebStreaming = await Self.probeWebStreaming(host: host, port: port) }
        return supportsWebStreaming
    }

    static func probeWebStreaming(host: String, port: Int) async -> Bool? {
        guard let url = DVRHost.url(scheme: "http", host: host, port: port, path: "/js/lib/websocket.cmd.js") else { return nil }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.httpMethod = "HEAD"
        guard let (_, resp) = try? await URLSession.shared.data(for: req), let http = resp as? HTTPURLResponse else { return nil }
        if http.statusCode == 200 { return true }
        if http.statusCode == 404 { return false }
        return nil
    }

    /// 在線頻道（同時作為 Session 保活）
    // MARK: - 雲台

    public enum PTZAction: String, Sendable, CaseIterable {
        case up = "Up", down = "Down", left = "Left", right = "Right"
        case leftUp = "LeftUp", leftDown = "LeftDown", rightUp = "RightUp", rightDown = "RightDown"
        case zoomIn = "ZoomIn", zoomOut = "ZoomOut", near = "Near", far = "Far"
        case irisOpen = "IrisOpen", irisClose = "IrisClose", stop = "StopAction"
    }

    /// 支援雲台的頻道（查詢失敗或韌體不支援時回傳空集合）
    public func ptzChannelIds() async -> Set<String> {
        (try? await withSession { try await $0.ptzChannelIds() }) ?? []
    }

    public func ptzMove(channelId: String, action: PTZAction, speed: Int = 4) async throws {
        try await withSession { try await $0.ptzMove(channelId: channelId, action: action.rawValue, speed: speed) }
    }

    public func ptzPresets(channelId: String) async throws -> [(index: Int, name: String)] {
        try await withSession { try await $0.ptzPresets(channelId: channelId) }
    }

    public func ptzGoToPreset(channelId: String, index: Int, speed: Int = 4) async throws {
        try await withSession { try await $0.ptzGoToPreset(channelId: channelId, index: index, speed: speed) }
    }

    public func onlineChannelIds() async throws -> Set<String> {
        try await withSession { try await $0.onlineChannelIds() }
    }

    /// 硬碟裡有錄影的頻道
    public func channelsWithRecordings() async throws -> Set<String> {
        try await withSession { try await $0.channelsWithRecordings() }
    }

    public func datesWithRecordings(channelId: String) async throws -> Set<String> {
        do {
            return Set(try await withSession { try await $0.datesWithRecordings(channelIds: [channelId]) })
        } catch NVMSError.device(_, let code) where Self.noRecordErrors.contains(code) {
            return []
        }
    }

    /// 與指定日期最接近、有錄影的前後日期（各為該 DVR 當地日期的 00:00）
    public func nearestRecordingDays(channelId: String, around day: Date) async throws -> (before: Date?, after: Date?) {
        let tz = effectiveTimeZone
        let days = try await datesWithRecordings(channelId: channelId).compactMap { tz.startOfDay(fromLocalDate: $0) }.sorted()
        let d = tz.startOfDay(for: day)
        return (days.last { $0 < d }, days.first { $0 > d })
    }

    /// `day` 所在的 DVR 當地日期（00:00 起到隔天 00:00 前）的錄影區段
    public func recordRanges(channelId: String, day: Date) async throws -> [RecordRange] {
        let tz = effectiveTimeZone
        let (start, end) = Self.dayInterval(day, tz)
        let segs: [RecordSegment]
        do {
            segs = try await withSession {
                try await $0.recordLog(channelId: channelId, start: tz.localString(from: start), end: tz.localString(from: end))
            }
        } catch NVMSError.device(_, let code) where Self.noRecordErrors.contains(code) {
            return []
        }
        return segs.compactMap { s in
            guard let a = tz.date(fromLocalString: s.start), let b = tz.date(fromLocalString: s.end) else { return nil }
            return RecordRange(type: s.type, start: a, end: b)
        }.sorted { $0.start < $1.start }
    }

    /// DVR 當地日期的起點與最後一秒（夏令時間轉換日為 23 或 25 小時）
    static func dayInterval(_ day: Date, _ tz: DVRTimeZone) -> (start: Date, end: Date) {
        let start = tz.startOfDay(for: day)
        let next = tz.startOfDay(for: start.addingTimeInterval(86400 + 3 * 3600))
        return (start, next.addingTimeInterval(-1))
    }

    // MARK: - 事件（移動偵測等）

    /// 事件：移動偵測、感應器、智慧偵測、手動錄影
    public struct RecordEvent: Sendable, Hashable, Identifiable {
        public enum Source: Sendable, Hashable { case recording, log }
        public let channelId: String
        public let type: String       // MOTION / SENSOR / INTELLIGENT / MANUAL / POS
        public let start: Date
        public let end: Date?
        public let source: Source
        public var id: String { "\(channelId)|\(type)|\(start.timeIntervalSince1970)" }
    }

    /// 帳號沒有「日誌」權限（queryLog 回傳 536870953）：之後不再查詢
    public private(set) var alarmLogDenied = false

    /// 指定日期的事件。
    /// 1. 錄影區段中非排程的類型（DVR 設定為移動偵測錄影時，每次移動都是一段）
    /// 2. 系統日誌的移動偵測警報（帳號有日誌權限時；可補上全天排程錄影時的移動事件）
    public func events(channelIds: [String], day: Date) async -> [RecordEvent] {
        var out: [RecordEvent] = []
        for ch in channelIds {
            let r = (try? await recordRanges(channelId: ch, day: day)) ?? []
            out += r.filter { $0.type.uppercased() != "SCHEDULE" }
                .map { RecordEvent(channelId: ch, type: $0.type.uppercased(), start: $0.start, end: $0.end, source: .recording) }
        }
        out += await logEvents(channelIds: Set(channelIds), day: day, existing: out)
        return out.sorted { $0.start < $1.start }
    }

    private func logEvents(channelIds: Set<String>, day: Date, existing: [RecordEvent]) async -> [RecordEvent] {
        guard !alarmLogDenied else { return [] }
        let (start, end) = Self.dayInterval(day, effectiveTimeZone)
        let utc = Self.formatter(TimeZone(identifier: "UTC")!)
        let types = ["LOG_ALARM_MOTION", "LOG_ALARM_SENSOR", "LOG_ALARM_INTELLIGENT"]
        var items: [AlarmLogItem] = []
        do {
            var page = 1
            while page <= 10 {
                let p = page
                let r = try await withSession {
                    try await $0.alarmLog(start: utc.string(from: start), end: utc.string(from: end), types: types, pageIndex: p, pageSize: 200)
                }
                items += r.items
                if r.items.isEmpty || items.count >= r.total { break }
                page += 1
            }
        } catch NVMSError.device(_, let code) where code == 536_870_953 {
            alarmLogDenied = true
            return []
        } catch {
            return []
        }
        var out: [RecordEvent] = []
        for it in items {
            guard let t = utc.date(from: it.time) else { continue }
            let type: String
            switch it.type {
            case "LOG_ALARM_SENSOR": type = "SENSOR"
            case "LOG_ALARM_INTELLIGENT": type = "INTELLIGENT"
            default: type = "MOTION"
            }
            let chls = Set(([it.channelId].compactMap { $0 }) + it.triggerChannelIds).intersection(channelIds)
            for ch in chls {
                // 已有同頻道的事件錄影涵蓋這個時間：不重複列出
                let covered = (existing + out).contains {
                    $0.channelId == ch && $0.start.addingTimeInterval(-5) <= t && t <= ($0.end ?? $0.start).addingTimeInterval(5)
                }
                if !covered { out.append(RecordEvent(channelId: ch, type: type, start: t, end: nil, source: .log)) }
            }
        }
        return out
    }

    public func disconnect() async {
        await client.logout()
        if let p = privateClient { await p.disconnect() }
        privateClient = nil
    }

    public func setForcePrivateProtocol(_ on: Bool) { forcePrivateProtocol = on }

    // MARK: - 影像串流（自動選擇 WebSocket 或私有協定）

    public var usesPrivateProtocol: Bool { forcePrivateProtocol || supportsWebStreaming == false }

    func channel(_ id: String) -> DVRChannel? { channels.first { $0.id == id } }

    /// 取得已登入的私有協定連線（共用一條 TCP；斷線時重連）
    private func privateSession() async throws -> TVTPrivateClient {
        if let c = privateClient, await c.isConnected { return c }
        if let t = privateConnectTask { return try await t.value }
        // 私有協定帳密被拒：每格畫面都會重連，連續失敗會讓 DVR 鎖帳號。
        // 第一次被拒後等 5 分鐘再試一次（可能只是暫時的）；再被拒就停止，直到使用者重新連線（建立新的連線物件）。
        if let b = privateLoginBlocked, b.until.map({ $0 > Date() }) ?? true { throw b.error }
        let host = host, port = servicePort, user = username, provider = passwordProvider
        let sn = serialNumber
        let t = Task<TVTPrivateClient, Error> {
            let c = TVTPrivateClient(host: host, port: port)
            try await c.connect(user: user, password: try provider())
            // 確認影像服務 Port 連到的是同一台設備：私有協定登入回應含設備序號，須與網頁 API 的 sn 相同。
            // 同一個外網 IP 後面有多台 DVR 時，Port 設錯會連到另一台（帳號相同就能登入），畫面會變成別台的攝影機。
            if let sn, (await c.loginReply).range(of: Data(sn.utf8)) == nil {
                await c.disconnect()
                throw NVMSError.transport(Self.servicePortMismatchMessage(port))
            }
            return c
        }
        privateConnectTask = t
        defer { privateConnectTask = nil }
        let c: TVTPrivateClient
        do { c = try await t.value } catch {
            if case TVTPrivateClient.ClientError.loginFailed = error {
                privateLoginFailures += 1
                privateLoginBlocked = (privateLoginFailures >= 2 ? nil : Date().addingTimeInterval(300), error)
            }
            throw error
        }
        privateLoginBlocked = nil
        privateLoginFailures = 0
        privateClient = c
        return c
    }

    public func openLive(channelId: String, mainStream: Bool, audio: Bool = false) async throws -> MediaStream {
        if channels.isEmpty { _ = try await connect() }
        if usesPrivateProtocol {
            guard let ch = channel(channelId) else { throw NVMSError.badXML("找不到頻道") }
            return try await openPrivateLive(ch, mainStream: mainStream)
        }
        // DVR 的網頁伺服器同時只接受有限條 WebSocket（實測 TD-2716NE-HC 為 6 條），
        // 超過時改用私有協定（一條 TCP 可同時傳多路，SuperLive Plus 也是如此）。
        if let cap = webLiveCap, activeWebLive >= cap, let ch = channel(channelId),
           let ms = try? await openPrivateLiveIfAvailable(ch, mainStream: mainStream) {
            return ms
        }
        let sid = try await sessionId()
        do {
            var ms = try await MediaStream.webSocket(host: host, port: port, sessionId: sid, live: true) { ws in
                try await ws.openPreview(channelId: channelId, streamIndex: mainStream ? 1 : 2)
            }
            activeWebLive += 1
            let inner = ms.close
            let closed = FlagBox()
            ms.close = { [weak self] in
                await inner()
                if closed.setOnce() { await self?.webLiveClosed() }
            }
            return ms
        } catch {
            // 連線層級被拒（非 DVR 指令錯誤）→ 視為已達 WebSocket 上限
            if case NVMSError.device = error { throw error }
            // 但網路中斷時 WebSocket 也會失敗：先確認 DVR 網頁 API 還有回應，
            // 沒回應就是連不到 DVR，不要誤判成上限（否則會跳出設定提示，且上限被永久調低）
            do { _ = try await onlineChannelIds() } catch {
                throw NVMSError.transport(Self.unreachableMessage)
            }
            webLiveCap = max(activeWebLive, 1)
            if let ch = channel(channelId), let ms = try? await openPrivateLiveIfAvailable(ch, mainStream: mainStream) {
                return ms
            }
            if let f = privateFailure { throw NVMSError.transport("\(Self.liveLimitMessage)；\(f)") }
            throw NVMSError.transport("\(Self.liveLimitMessage)，且無法連到影像服務 Port \(servicePort)（請在設備設定確認此 Port）")
        }
    }

    /// 超過 WebSocket 上限且私有協定連不上時的錯誤訊息開頭（App 用來顯示設定提示）
    public static let liveLimitMessage = "DVR 同時影像連線已達上限"

    /// 網路中斷或 DVR 沒有回應
    public static let unreachableMessage = "無法連線到 DVR（網路中斷或 DVR 沒有回應），稍後自動重試"

    static func servicePortMismatchMessage(_ port: Int) -> String {
        "影像服務 Port \(port) 連到的是另一台設備（序號不符），請在設定中修正此 DVR 的影像服務 Port"
    }

    /// 網頁 API 的設備序號（用來確認私有協定連到同一台設備）
    private var serialNumber: String?
    /// 私有協定登入被拒：到此時間前不再嘗試（until 為 nil＝不再嘗試）
    private var privateLoginBlocked: (until: Date?, error: Error)?
    private var privateLoginFailures = 0
    /// 最近一次私有協定連線失敗的原因（顯示給使用者）
    private var privateFailure: String?

    /// 目前開著的 WebSocket 即時串流數與偵測到的上限
    private var activeWebLive = 0
    private var webLiveCap: Int?
    /// 私有協定連不上時，暫停嘗試到此時間（避免每格都等逾時）
    private var privateRetryAfter: Date?

    private func webLiveClosed() {
        activeWebLive = max(activeWebLive - 1, 0)
        // 全部關閉後重新偵測上限（避免一次誤判讓之後一直走私有協定）
        if activeWebLive == 0 { webLiveCap = nil }
    }

    private func openPrivateLiveIfAvailable(_ ch: DVRChannel, mainStream: Bool) async throws -> MediaStream {
        if let t = privateRetryAfter, t > Date() { throw NVMSError.transport(privateFailure ?? "私有協定暫時無法連線") }
        do { return try await openPrivateLive(ch, mainStream: mainStream) } catch {
            privateRetryAfter = Date().addingTimeInterval(60)
            if case NVMSError.transport(let m) = error, m.hasPrefix("影像服務 Port") { privateFailure = m } else { privateFailure = nil }
            throw error
        }
    }

    private func openPrivateLive(_ ch: DVRChannel, mainStream: Bool) async throws -> MediaStream {
        let c = try await privateSession()
        let (task, frames) = try await c.openLive(channelGUID: ch.id, chNo: ch.index, streamType: mainStream ? 1 : 2)
        let audioTask = AudioTaskBox()
        var ms = MediaStream(frames: frames, acknowledge: { _ in }, setKeyFrameOnly: nil,
                             close: {
                                 if let t = audioTask.take() { await c.closeLiveAudio(channelGUID: ch.id, chNo: ch.index, task: t) }
                                 await c.closeLive(channelGUID: ch.id, chNo: ch.index, task: task)
                             },
                             transport: "私有協定")
        // 聲音：獨立的 0x501／0x502 任務，可在串流中途開關
        ms.setAudio = { on in
            if on {
                guard audioTask.peek() == nil else { return }
                if let t = try? await c.openLiveAudio(channelGUID: ch.id, chNo: ch.index) { audioTask.set(t) }
            } else if let t = audioTask.take() {
                await c.closeLiveAudio(channelGUID: ch.id, chNo: ch.index, task: t)
            }
        }
        return ms
    }

    public func openPlayback(channelId: String, start: Date, end: Date, mainStream: Bool,
                             typeMask: [String]) async throws -> MediaStream {
        if channels.isEmpty { _ = try await connect() }
        if usesPrivateProtocol {
            guard let ch = channel(channelId) else { throw NVMSError.badXML("找不到頻道") }
            let c = try await privateSession()
            let (task, frames) = try await c.openPlayback(chNo: ch.index, start: start, end: end)
            return MediaStream(frames: frames, acknowledge: { idx in await c.acknowledge(task: task, index: idx) },
                               setKeyFrameOnly: nil,
                               close: { await c.closePlayback(task: task, chNo: ch.index, start: start, end: end) },
                               transport: "私有協定")
        }
        let sid = try await sessionId()
        return try await MediaStream.webSocket(host: host, port: port, sessionId: sid, live: false) { ws in
            try await ws.openPlayback(channelId: channelId, start: Int(start.timeIntervalSince1970),
                                      end: Int(end.timeIntervalSince1970), streamIndex: mainStream ? 0 : 1, typeMask: typeMask)
        }
    }

    static func formatter(_ tz: TimeZone) -> DateFormatter {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = tz
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }
}

/// 私有協定即時聲音任務 GUID（跨 Task 共用）
final class AudioTaskBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: Data?
    func set(_ t: Data) { lock.withLock { task = t } }
    func peek() -> Data? { lock.withLock { task } }
    func take() -> Data? { lock.withLock { defer { task = nil }; return task } }
}
