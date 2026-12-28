import DVRKit
import Observation
import SwiftUI

/// Apple TV 版：重點是長時間當監控牆。開啟後直接進入上次的監控牆，不需要操作。
@main
struct DVRViewerTVApp: App {
    @State private var store = TVStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            HomeView()
                .environment(store)
                .onChange(of: scenePhase, initial: true) { _, phase in
                    switch phase {
                    case .active: store.resumeAll()
                    case .background: store.suspendAll()
                    default: break   // .inactive（控制中心）不中斷
                    }
                }
        }
    }
}

/// 監控牆的內容
enum WallSource: Hashable, Codable {
    /// 所有 DVR 的攝影機
    case all
    case device(UUID)
    case custom(UUID)
}

/// Apple TV 版的 DVR 清單。清單存在 UserDefaults（見 `LocalStore`），密碼存在這台 Apple TV 的鑰匙圈。
@Observable
@MainActor
final class TVStore: CloudSyncStore {
    private(set) var devices: [DeviceModel] = []
    private(set) var customViews: [CustomView] = []
    let bookmarks = BookmarkStore()
    let sync = CloudSync()

    init() {
        devices = DevicePersistence.load().map { makeModel($0) }
        customViews = CustomViewPersistence.load()
        bookmarks.onChanged = { [weak self] in self?.sync.localChanged() }
        sync.attach(self)
    }

    // MARK: - 前景／背景

    /// 回到電視主畫面後 tvOS 會暫停 App、連線隨之失效：主動斷線，回來再重新登入
    private var suspended = false

    func suspendAll() {
        guard !suspended else { return }
        suspended = true
        LiveStreamPool.shared.stopAll()
        devices.forEach { $0.stop() }
    }

    func resumeAll() {
        if suspended {
            suspended = false
            devices.forEach { $0.reconnect() }
        } else {
            devices.forEach { $0.start() }
        }
        sync.refresh()
    }

    // MARK: - DVR

    func device(_ id: UUID) -> DeviceModel? { devices.first { $0.id == id } }

    /// 新增，或更新同一台。password 為 nil 表示不變更
    func save(_ config: DeviceConfig, password: String?) throws {
        if let password { try KeychainStore.setPassword(password, for: config.id) }
        if let m = device(config.id) {
            m.apply(config)
            if password != nil { m.reconnect(retryLogin: true) }
        } else {
            let m = makeModel(config)
            devices.append(m)
            m.start()
        }
        persist()
    }

    func delete(_ m: DeviceModel) {
        m.stop()
        devices.removeAll { $0.id == m.id }
        KeychainStore.deletePassword(for: m.id)
        customViews = customViews.map { v in var v = v; v.remove(device: m.id); return v }
        CustomViewPersistence.save(customViews)
        bookmarks.remove(device: m.id)
        persist()
    }

    private func makeModel(_ c: DeviceConfig) -> DeviceModel {
        let m = DeviceModel(config: c)
        m.onConfigChanged = { [weak self] in self?.persist() }
        return m
    }

    private func persist() {
        DevicePersistence.save(devices.map(\.config))
        sync.localChanged()
    }

    // MARK: - 同步

    func applySynced(_ configs: [UUID: DeviceConfig], order: [UUID]) {
        for m in devices where configs[m.id] == nil {   // 其他裝置刪除的
            m.stop()
            KeychainStore.deletePassword(for: m.id)
        }
        let old = Dictionary(devices.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let list = Self.ordered(configs, order: order, current: devices.map(\.id)).map { c -> DeviceModel in
            if let m = old[c.id] {
                if m.config != c { m.apply(c) }
                return m
            }
            let m = makeModel(c)
            if !suspended { m.start() }
            return m
        }
        if list.map(\.id) != devices.map(\.id) { devices = list }
        DevicePersistence.save(devices.map(\.config))
    }

    func applySynced(customViews list: [CustomView]) {
        guard list != customViews else { return }
        customViews = list
        CustomViewPersistence.save(list)
    }

    // MARK: - 監控牆

    /// 自訂畫面（略過沒有放攝影機的）
    var usableCustomViews: [CustomView] { customViews.filter { !$0.isEmpty } }

    func title(_ source: WallSource) -> String {
        switch source {
        case .all: "全部攝影機"
        case .device(let id): device(id)?.config.name ?? "DVR"
        case .custom(let id): customViews.first { $0.id == id }?.name ?? "自訂畫面"
        }
    }

    func exists(_ source: WallSource) -> Bool {
        switch source {
        case .all: !devices.isEmpty
        case .device(let id): device(id) != nil
        case .custom(let id): customViews.contains { $0.id == id }
        }
    }

    /// 監控牆上的攝影機：略過沒接攝影機的空頻道、這台 Apple TV 沒有的 DVR
    func cameras(_ source: WallSource) -> [CameraRef] {
        switch source {
        case .all: devices.flatMap { all(in: $0) }
        case .device(let id): device(id).map { all(in: $0) } ?? []
        case .custom(let id):
            customViews.first { $0.id == id }?.cameras.filter { device($0.deviceID) != nil } ?? []
        }
    }

    private func all(in d: DeviceModel) -> [CameraRef] { d.videoChannels.map { CameraRef(deviceID: d.id, channelID: $0.id) } }

    /// 監控牆用到的 DVR
    func devices(in source: WallSource) -> [DeviceModel] {
        switch source {
        case .all: devices
        case .device(let id): device(id).map { [$0] } ?? []
        case .custom:
            Set(cameras(source).map(\.deviceID)).compactMap { device($0) }.sorted { $0.config.name < $1.config.name }
        }
    }

    // MARK: - 上次的監控牆

    private static let lastKey = "tv.lastWall"

    var lastWall: WallSource? {
        get {
            UserDefaults.standard.data(forKey: Self.lastKey).flatMap { try? JSONDecoder().decode(WallSource.self, from: $0) }
                .flatMap { exists($0) ? $0 : nil }
        }
        set { UserDefaults.standard.set(newValue.flatMap { try? JSONEncoder().encode($0) }, forKey: Self.lastKey) }
    }
}
