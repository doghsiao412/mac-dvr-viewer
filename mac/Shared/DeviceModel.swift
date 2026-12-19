import DVRKit
import Foundation
import Observation

/// 一台 DVR 的執行期狀態：連線、頻道、在線狀態、自動重連與 Session 保活。
@Observable
@MainActor
final class DeviceModel: Identifiable {
    enum Status: Equatable {
        case disconnected
        case connecting
        case online
        case error(String)

        var text: String {
            switch self {
            case .disconnected: return "未連線"
            case .connecting: return "連線中…"
            case .online: return "已連線"
            case .error(let e): return e
            }
        }
    }

    var config: DeviceConfig
    private(set) var connection: DVRConnection
    private(set) var status: Status = .disconnected
    private(set) var channels: [DVRChannel] = []
    private(set) var online: Set<String> = []
    /// 有錄影的頻道（nil＝還沒查到）
    private(set) var recorded: Set<String>?
    /// 空頻道：沒有錄影、主串流也沒有資料（類比輸入沒接攝影機時 DVR 只送黑畫面子串流）。
    /// 只存在這台機器（UserDefaults），不進同步檔。DVR 分割畫面會略過，側邊欄顯示灰色。
    private(set) var emptyChannels: Set<String> = []
    private(set) var info: DVRConnection.DeviceInfo?
    /// DVR 自己設定的時區（連線後讀取；nil＝尚未讀到或韌體不提供）
    private(set) var dvrTimeZone: DVRTimeZone?
    /// 支援雲台的頻道
    private(set) var ptzChannels: Set<String> = []
    /// nil = 未知；false = 韌體不支援 WebSocket 影像串流
    private(set) var webStreaming: Bool?
    /// 這台裝置的鑰匙圈沒有此 DVR 的密碼（例如從其他 Mac 同步過來）
    private(set) var needsPassword = false
    /// DVR 回報帳號或密碼錯誤：停止自動重試（再試會把帳號鎖住），等使用者重新輸入密碼或手動重新連線
    private(set) var passwordRejected = false
    private var loop: Task<Void, Never>?
    /// 自動帶入 DVR 設定的影像服務 Port 後呼叫（由 Store 存檔／同步）
    var onConfigChanged: (() -> Void)?

    nonisolated var id: UUID { _id }
    private nonisolated let _id: UUID

    init(config: DeviceConfig) {
        self.config = config
        self._id = config.id
        self.connection = Self.makeConnection(config)
        self.emptyChannels = Set(UserDefaults.standard.stringArray(forKey: "emptyChannels.\(config.id.uuidString)") ?? [])
    }

    static func makeConnection(_ c: DeviceConfig) -> DVRConnection {
        let id = c.id
        // 未自訂影像服務 Port 時，登入後改用 DVR 自己設定的 Port
        return DVRConnection(host: c.host, port: c.port, username: c.username, servicePort: c.servicePort ?? 6036,
                             autoDetectServicePort: c.servicePort == nil) {
            try KeychainStore.password(for: id)
        }
    }

    /// 設定變更（主機／帳號）後重建連線
    func apply(_ newConfig: DeviceConfig) {
        let needsReconnect = newConfig.host != config.host || newConfig.port != config.port
            || newConfig.username != config.username || newConfig.servicePort != config.servicePort
        let credentialsChanged = newConfig.host != config.host || newConfig.port != config.port || newConfig.username != config.username
        config = newConfig
        if needsReconnect { reconnect(retryLogin: credentialsChanged) }
    }

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in await self?.run() }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        let c = connection
        Task { await c.disconnect() }
        status = .disconnected
    }

    /// 重建連線。retryLogin：使用者重新輸入密碼或手動按「重新連線」時為 true，會再試一次登入；
    /// 自動的重連（例如 iPhone 回到前景）保持 false，密碼被拒後不再送登入。
    func reconnect(retryLogin: Bool = false) {
        if retryLogin { passwordRejected = false }
        loop?.cancel()
        loop = nil
        let old = connection
        Task { await old.disconnect() }
        connection = Self.makeConnection(config)
        start()
    }

    private func run() async {
        var retry: Double = 5
        while !Task.isCancelled {
            if passwordRejected {
                status = .error(Self.passwordRejectedMessage)
                return
            }
            status = .connecting
            do {
                let conn = connection
                channels = try await conn.connect()
                info = await conn.info
                dvrTimeZone = await conn.timeZone
                await adoptDetectedServicePort(conn)
                // 已知的韌體類型不覆蓋成未知（避免所有畫面停下來）
                if let w = await conn.supportsWebStreaming { webStreaming = w }
                online = (try? await conn.onlineChannelIds()) ?? Set(channels.map(\.id))
                if let r = try? await conn.channelsWithRecordings() {
                    recorded = r
                    setEmpty(emptyChannels.subtracting(r))  // 之後接上攝影機開始錄影：取消空頻道
                }
                ptzChannels = await conn.ptzChannelIds()
                status = .online
                needsPassword = false
                retry = 5
                // 保活與在線狀態：每 30 秒；韌體類型仍未知時每 5 秒再偵測
                while !Task.isCancelled {
                    if webStreaming == nil {
                        try await Task.sleep(for: .seconds(5))
                        if let w = await conn.reprobeWebStreamingIfNeeded() { webStreaming = w }
                        continue
                    }
                    try await Task.sleep(for: .seconds(30))
                    online = try await conn.onlineChannelIds()
                }
            } catch is CancellationError {
                return
            } catch {
                if Task.isCancelled { return }
                if let k = error as? KeychainStore.KeychainError, case .notFound = k { needsPassword = true }
                if let n = error as? NVMSError, n.isWrongCredentials {
                    passwordRejected = true
                    status = .error("\(n.description)。\(Self.passwordRejectedMessage)")
                    return
                }
                status = .error(Self.describe(error))
                try? await Task.sleep(for: .seconds(retry))
                retry = min(retry * 2, 60)
            }
        }
    }

    /// 未自訂影像服務 Port 時，把 DVR 設定的 Port 存回設定（連線本身已在登入時改用）
    private func adoptDetectedServicePort(_ conn: DVRConnection) async {
        guard config.servicePort == nil, let d = await conn.detectedServicePort, d != 6036, conn === connection else { return }
        config.servicePort = d
        onConfigChanged?()
    }

    static let passwordRejectedMessage = "已停止自動重試，避免帳號被鎖；請在「編輯…」重新輸入密碼，或確認後按「重新連線」"

    static func describe(_ e: Error) -> String {
        if let n = e as? NVMSError { return n.description }
        if let k = e as? KeychainStore.KeychainError {
            if case .notFound = k {
                #if os(macOS)
                return "這台 Mac 尚未輸入密碼"
                #else
                return "這台 iPhone 尚未輸入密碼"
                #endif
            }
            return k.localizedDescription
        }
        return e.localizedDescription
    }

    // MARK: - 時區

    /// 回放、事件、下載的日期與時間一律以 DVR 的時區為準（與錄影畫面上的時間一致）；讀不到時用裝置時區
    var timeZone: DVRTimeZone { dvrTimeZone ?? .device }

    /// DVR 時區與這台裝置不同時的提示，例如「時間以 DVR 時區（UTC+8）顯示」
    var timeZoneNotice: String? {
        guard let z = dvrTimeZone, z.differs(from: .current) else { return nil }
        return "時間以 DVR 時區（\(z.label())）顯示"
    }

    // MARK: - 頻道顯示

    var orderedChannels: [DVRChannel] {
        let order = config.channelOrder
        guard !order.isEmpty else { return channels }
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })   // 同步檔被手動改出重複項目時不當掉
        return channels.sorted { (rank[$0.id] ?? Int.max, $0.index) < (rank[$1.id] ?? Int.max, $1.index) }
    }

    func displayName(_ channelID: String) -> String {
        if let a = config.channelAliases[channelID], !a.isEmpty { return a }
        return channels.first { $0.id == channelID }?.name ?? "頻道"
    }

    func isOnline(_ channelID: String) -> Bool { online.contains(channelID) }

    func isEmpty(_ channelID: String) -> Bool { emptyChannels.contains(channelID) }

    /// 排除空頻道的頻道清單（DVR 分割畫面用）
    var videoChannels: [DVRChannel] { orderedChannels.filter { !emptyChannels.contains($0.id) } }

    /// 主串流完全沒有資料：沒有錄影的頻道就視為空頻道
    func noteMainStreamNoData(_ channelID: String) {
        guard let recorded, !recorded.contains(channelID) else { return }
        setEmpty(emptyChannels.union([channelID]))
    }

    /// 主串流有畫面：一定不是空頻道
    func noteMainStreamOK(_ channelID: String) {
        guard emptyChannels.contains(channelID) else { return }
        setEmpty(emptyChannels.subtracting([channelID]))
    }

    private var emptyKey: String { "emptyChannels.\(id.uuidString)" }

    private func setEmpty(_ s: Set<String>) {
        guard s != emptyChannels else { return }
        emptyChannels = s
        UserDefaults.standard.set(Array(s).sorted(), forKey: emptyKey)
    }

    /// 影像傳輸方式（顯示用）
    var transportText: String {
        switch webStreaming {
        case true: return "影像：WebSocket（Port \(config.port)）"
        case false: return "影像：TVT 私有協定（Port \(config.servicePort ?? 6036)）"
        default: return "影像：偵測中"
        }
    }
}
