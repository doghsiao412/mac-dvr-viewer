#if os(macOS)
import AppKit
#endif
import DVRKit
import Foundation
import Observation
import Security

/// 同步的對象（iPhone 的 PhoneStore、Mac 的 AppStore）
@MainActor
protocol CloudSyncStore: AnyObject {
    var devices: [DeviceModel] { get }
    /// 套用同步結果：新增、修改、移除，並依順序排列（沒列在順序裡的排最後）
    func applySynced(_ configs: [UUID: DeviceConfig], order: [UUID])
    var customViews: [CustomView] { get }
    /// 套用同步後的自訂畫面（已排好順序，包含這台還沒同步的空畫面）
    func applySynced(customViews: [CustomView])
    var bookmarks: BookmarkStore { get }
}

extension CloudSyncStore {
    var configsByID: [UUID: DeviceConfig] { Dictionary(devices.map { ($0.id, $0.config) }, uniquingKeysWith: { a, _ in a }) }

    /// 依同步的順序排列設定
    static func ordered(_ configs: [UUID: DeviceConfig], order: [UUID], current: [UUID]) -> [DeviceConfig] {
        var seen = Set<UUID>()
        let known = (order + current).filter { configs[$0] != nil && seen.insert($0).inserted }
        let rest = configs.values.filter { !seen.contains($0.id) }.sorted { ($0.name, $0.id.uuidString) < ($1.name, $1.id.uuidString) }
        return known.compactMap { configs[$0] } + rest
    }
}

/// 用 iCloud 在自己的 iPhone、iPad、Mac 與 Apple TV 之間同步 DVR 清單、自訂畫面與錄影書籤（預設關閉，在設定開啟）。
///
/// - 設定（名稱、位址、Port、帳號、頻道名稱與順序、DVR 順序）：iCloud 鍵值儲存，每台 DVR 一筆，
///   以 `SyncMerge` 逐台合併，兩台裝置改不同的 DVR 不會互相蓋掉
/// - 自訂畫面：同樣的做法，每個畫面一筆。攝影機指向還沒同步到的 DVR 時照樣保留，不可過濾後寫回去
/// - 錄影書籤：逐筆合併，但依 ID 分成 16 組存放（`SyncMerge.shards`），不會用完 iCloud 的鍵數
/// - 密碼：iCloud 鑰匙圈（`SyncedPasswords`），不放進鍵值儲存
@Observable
@MainActor
final class CloudSync {
    typealias Records = [UUID: SyncRecord<DeviceConfig>]
    typealias ViewRecords = [UUID: SyncRecord<CustomView>]
    typealias MarkRecords = [UUID: SyncRecord<Bookmark>]

    private(set) var enabled = UserDefaults.standard.bool(forKey: enabledKey)
    private(set) var lastReceived = UserDefaults.standard.object(forKey: receivedKey) as? Date
    /// 按下「立即同步」的結果（顯示在設定頁，只保留到關閉 App）
    private(set) var requested: (at: Date, ok: Bool)?
    /// 同步自動停止的原因（顯示在設定頁）
    private(set) var notice: String?

    @ObservationIgnored private weak var store: (any CloudSyncStore)?
    @ObservationIgnored private var records: Records = [:]
    @ObservationIgnored private var order = Order(modified: .distantPast, ids: [])
    @ObservationIgnored private var viewRecords: ViewRecords = [:]
    @ObservationIgnored private var viewOrder = Order(modified: .distantPast, ids: [])
    @ObservationIgnored private var markRecords: MarkRecords = [:]
    /// 併掉的重複 DVR：被取代的 ID → 保留的 ID。也放上 iCloud，晚到的自訂畫面與書籤才找得到正確的 DVR
    @ObservationIgnored private var aliases: [UUID: UUID] = [:]
    @ObservationIgnored private var applying = false
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var activeObserver: NSObjectProtocol?
    private var cloud: NSUbiquitousKeyValueStore { .default }

    private struct Order: Codable, Equatable { var modified: Date; var ids: [UUID] }
    private struct Saved: Codable {
        var records: Records
        var order: Order
        // 自訂畫面後來才加入：舊版的存檔沒有
        var viewRecords: ViewRecords?
        var viewOrder: Order?
        var aliases: [UUID: UUID]?
        // 書籤：2.2 才加入
        var markRecords: MarkRecords?
    }

    private static let enabledKey = "cloudSync.enabled", enabledAtKey = "cloudSync.enabledAt", receivedKey = "cloudSync.lastReceived"
    private static let devicePrefix = "device.", orderKey = "order", clearedKey = "clearedAt", pingKey = "ping"
    private static let viewPrefix = "view.", viewOrderKey = "viewOrder", aliasPrefix = "alias.", markPrefix = "marks."
    private static let file = "cloud-sync.json"

    /// 這個 App 有沒有 iCloud 權限。Mac 的除錯版、自行編譯的版本沒有；iPhone 正式簽章都有
    static let available: Bool = {
        #if os(macOS)
        guard let t = SecTaskCreateFromSelf(nil) else { return false }
        return SecTaskCopyValueForEntitlement(t, "com.apple.developer.ubiquity-kvstore-identifier" as CFString, nil) != nil
        #else
        return true
        #endif
    }()

    // MARK: - 開始

    func attach(_ store: any CloudSyncStore) {
        self.store = store
        guard enabled, Self.available else { return }
        if let d = LocalStore.read(Self.file), let s = try? JSONDecoder().decode(Saved.self, from: d) {
            records = s.records
            order = s.order
            aliases = s.aliases ?? [:]
            if let v = s.viewRecords, let o = s.viewOrder { viewRecords = v; viewOrder = o } else { seedViews() }
            if let m = s.markRecords { markRecords = m } else { seedMarks() }
        } else {
            seed()
        }
        begin()
    }

    /// 本機已有的 DVR 用最舊的時間：iCloud 已有同一台時以 iCloud 為準，只有本機有的則加上去
    private func seed() {
        let items = store?.configsByID ?? [:]
        let now = Date()
        records = SyncMerge.update([:], with: items, now: SyncMerge.initialStamp).mapValues {
            SyncRecord(modified: $0.modified, created: now, value: $0.value)
        }
        order = Order(modified: .distantPast, ids: store?.devices.map(\.id) ?? [])
        aliases = [:]
        seedViews()
        seedMarks()
    }

    private func seedViews() {
        let items = (store?.customViews ?? []).filter { !$0.isEmpty }
        let now = Date()
        viewRecords = SyncMerge.update([:], with: Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), now: SyncMerge.initialStamp)
            .mapValues { SyncRecord(modified: $0.modified, created: now, value: $0.value) }
        viewOrder = Order(modified: .distantPast, ids: items.map(\.id))
    }

    private func seedMarks() {
        let now = Date()
        markRecords = SyncMerge.update([:], with: marksByID, now: SyncMerge.initialStamp)
            .mapValues { SyncRecord(modified: $0.modified, created: now, value: $0.value) }
    }

    private var marksByID: [UUID: Bookmark] {
        Dictionary((store?.bookmarks.list ?? []).map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private func begin() {
        KeychainStore.setFallback { SyncedPasswords.password(for: $0) }
        if observer == nil {
            observer = NotificationCenter.default.addObserver(
                forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: cloud, queue: .main) { [weak self] n in
                let reason = n.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int
                MainActor.assumeIsolated { self?.changedExternally(reason) }
            }
            #if os(macOS)
            // Mac 沒有「回到前景」的流程：切回 App 時檢查一次（iPhone 由 PhoneStore 呼叫）
            activeObserver = NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
            #endif
        }
        cloud.synchronize()
        reconcile()
    }

    private func end() {
        enabled = false
        UserDefaults.standard.set(false, forKey: Self.enabledKey)
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        if let activeObserver { NotificationCenter.default.removeObserver(activeObserver) }
        activeObserver = nil
        KeychainStore.setFallback(nil)
        records = [:]
        viewRecords = [:]
        markRecords = [:]
        aliases = [:]
        requested = nil
        LocalStore.remove(Self.file)
    }

    // MARK: - 使用者操作

    func enable() {
        guard !enabled, Self.available else { return }
        enabled = true
        notice = nil
        UserDefaults.standard.set(true, forKey: Self.enabledKey)
        UserDefaults.standard.set(Date(), forKey: Self.enabledAtKey)
        // 這台裝置已有的密碼放進 iCloud 鑰匙圈；那裡已有的不覆蓋
        for id in store?.devices.map(\.id) ?? [] where SyncedPasswords.password(for: id) == nil {
            if let p = try? KeychainStore.password(for: id) { SyncedPasswords.set(p, for: id) }
        }
        seed()
        begin()
    }

    /// 只停止這台裝置的同步；裝置上的 DVR 與 iCloud 裡的資料都保留
    func disable() { end() }

    /// 立即同步：合併一次，並改寫一個時間戳記，讓 iCloud 馬上有東西要送、其他裝置也會收到通知。
    /// 實際傳送由系統安排，App 無法得知其他裝置何時收到
    func syncNow() {
        guard enabled else { return }
        cloud.set(Date().timeIntervalSince1970, forKey: Self.pingKey)
        reconcile()
        guard enabled else { return }   // 其他裝置刪除了 iCloud 資料：合併時已停止
        let ok = cloud.synchronize()
        adoptPasswords()
        requested = (Date(), ok)
    }

    /// 刪除 iCloud 上的設定與密碼，並停止所有裝置的同步（各裝置自己的 DVR 保留）
    func deleteCloudData() {
        for k in cloud.dictionaryRepresentation.keys where k != Self.clearedKey { cloud.removeObject(forKey: k) }
        cloud.set(Date().timeIntervalSince1970, forKey: Self.clearedKey)
        cloud.synchronize()
        // 先確認每台的密碼都在本機，再刪除 iCloud 鑰匙圈的
        for id in store?.devices.map(\.id) ?? [] { _ = try? KeychainStore.password(for: id) }
        end()
        SyncedPasswords.deleteAll()
    }

    // MARK: - 本機變更

    /// DVR 清單、自訂畫面或書籤有任何變更時由 App 的 store 呼叫
    func localChanged() {
        guard enabled, !applying, let store else { return }
        let now = Date()
        records = SyncMerge.update(records, with: store.configsByID, now: now)
        let ids = store.devices.map(\.id)
        if ids != order.ids { order = Order(modified: now, ids: ids) }
        // 沒放過攝影機的空畫面（例如 Mac 自動建立的第一個）先不送出去
        let views = store.customViews.filter { !$0.isEmpty || viewRecords[$0.id]?.value != nil }
        viewRecords = SyncMerge.update(viewRecords, with: Dictionary(views.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), now: now)
        if views.map(\.id) != viewOrder.ids { viewOrder = Order(modified: now, ids: views.map(\.id)) }
        markRecords = SyncMerge.update(markRecords, with: marksByID, now: now)
        reconcile()
    }

    func passwordChanged(_ password: String, for id: UUID) {
        guard enabled else { return }
        // 寫不進去時刪掉舊的，否則下次會把舊密碼當成其他裝置改的而蓋回來
        if !SyncedPasswords.set(password, for: id) { SyncedPasswords.delete(id) }
    }

    func deviceDeleted(_ id: UUID) {
        if enabled { SyncedPasswords.delete(id) }
    }

    /// 回到前景：要求 iCloud 更新，並套用其他裝置改過的密碼（鑰匙圈沒有變更通知）
    func refresh() {
        guard enabled else { return }
        cloud.synchronize()
        reconcile()
        adoptPasswords()
    }

    // MARK: - 合併

    private func changedExternally(_ reason: Int?) {
        guard enabled else { return }
        if reason == NSUbiquitousKeyValueStoreAccountChange {
            // 換了 Apple 帳號：不把這台裝置的 DVR 送進另一個帳號
            end()
            notice = "iCloud 帳號已變更，已停止同步。需要的話請重新開啟。"
            return
        }
        if reason == NSUbiquitousKeyValueStoreQuotaViolationChange {
            notice = "iCloud 同步空間已滿，新的變更可能沒有同步。"
            return
        }
        lastReceived = Date()
        UserDefaults.standard.set(lastReceived, forKey: Self.receivedKey)
        reconcile()
        adoptPasswords()
    }

    /// 合併本機與 iCloud：結果套用到這台裝置，並把 iCloud 缺少或較舊的寫回去
    private func reconcile() {
        guard enabled, let store else { return }
        // 其他裝置按了「刪除 iCloud 上的資料」：這支也停止，不要再把資料送上去
        let enabledAt = UserDefaults.standard.object(forKey: Self.enabledAtKey) as? Date ?? .distantPast
        if cloud.double(forKey: Self.clearedKey) > enabledAt.timeIntervalSince1970 {
            end()
            notice = "iCloud 上的資料已從另一台裝置刪除，同步已停止。這台裝置的 DVR 仍保留。"
            return
        }
        let remote: Records = readCloud(Self.devicePrefix, id: \.id)
        let now = Date()
        var merged = SyncMerge.merge(records, remote)
        let d = SyncMerge.removingDuplicates(merged, now: now) { "\($0.host.lowercased())|\($0.port)|\($0.username)" }
        for (old, new) in d.replaced {
            if SyncedPasswords.password(for: new) == nil, let p = try? KeychainStore.password(for: old) { SyncedPasswords.set(p, for: new) }
            SyncedPasswords.delete(old)
        }
        merged = SyncMerge.pruning(d.records, deletedBefore: now.addingTimeInterval(-180 * 86400))
        let remoteOrder = decode(Order.self, cloud.data(forKey: Self.orderKey))
        if let r = remoteOrder, r.modified > order.modified { order = r }

        // 自訂畫面：先合併，再把指向重複 DVR 的攝影機改到保留的那台
        let remoteViews: ViewRecords = readCloud(Self.viewPrefix, id: \.id)
        let remoteAliases = readAliases()
        aliases = SyncMerge.resolved(aliases.merging(remoteAliases) { _, r in r }.merging(d.replaced) { _, n in n })
        var views = SyncMerge.merge(viewRecords, remoteViews)
        let map = aliases
        if !map.isEmpty {
            views = SyncMerge.rewriting(views, now: now) { v in
                guard v.slots.contains(where: { $0.map { map[$0.deviceID] != nil } ?? false }) else { return v }
                var v = v
                v.redirect(map)
                return v
            }
        }
        views = SyncMerge.pruning(views, deletedBefore: now.addingTimeInterval(-180 * 86400))
        let remoteViewOrder = decode(Order.self, cloud.data(forKey: Self.viewOrderKey))
        if let r = remoteViewOrder, r.modified > viewOrder.modified { viewOrder = r }

        // 書籤
        let remoteMarks = readMarks()
        var marks = SyncMerge.merge(markRecords, remoteMarks)
        if !map.isEmpty {
            marks = SyncMerge.rewriting(marks, now: now) { b in
                guard let id = map[b.camera.deviceID] else { return b }
                var b = b
                b.camera.deviceID = id
                return b
            }
        }
        marks = SyncMerge.pruning(marks, deletedBefore: now.addingTimeInterval(-180 * 86400))

        records = merged
        viewRecords = views
        markRecords = marks
        applying = true
        let localOnly = store.customViews.filter { views[$0.id] == nil }   // 還沒送出去的空畫面
        store.applySynced(merged.compactMapValues(\.value), order: order.ids)
        store.applySynced(customViews: SyncMerge.arranged(views, order: viewOrder.ids, current: store.customViews.map(\.id)).map { $0.normalized() } + localOnly)
        store.bookmarks.applySynced(marks.values.compactMap(\.value))
        applying = false

        let shards = SyncMerge.shards(marks), remoteShards = SyncMerge.shards(remoteMarks)
        for (k, s) in shards where remoteShards[k] != s {
            cloud.set(encode(Dictionary(uniqueKeysWithValues: s.map { ($0.key.uuidString, $0.value) })), forKey: Self.markPrefix + k)
        }
        for k in remoteShards.keys where shards[k] == nil { cloud.removeObject(forKey: Self.markPrefix + k) }

        for (id, r) in views where remoteViews[id] != r { cloud.set(encode(r), forKey: Self.viewPrefix + id.uuidString) }
        for id in remoteViews.keys where views[id] == nil { cloud.removeObject(forKey: Self.viewPrefix + id.uuidString) }
        if remoteViewOrder == nil || viewOrder.modified > remoteViewOrder!.modified { cloud.set(encode(viewOrder), forKey: Self.viewOrderKey) }
        for (old, new) in aliases where remoteAliases[old] != new { cloud.set(new.uuidString, forKey: Self.aliasPrefix + old.uuidString) }
        for (id, r) in merged where remote[id] != r { cloud.set(encode(r), forKey: Self.devicePrefix + id.uuidString) }
        for id in remote.keys where merged[id] == nil { cloud.removeObject(forKey: Self.devicePrefix + id.uuidString) }
        if remoteOrder == nil || order.modified > remoteOrder!.modified { cloud.set(encode(order), forKey: Self.orderKey) }
        if let data = encode(Saved(records: records, order: order, viewRecords: viewRecords, viewOrder: viewOrder, aliases: aliases, markRecords: markRecords)) {
            LocalStore.write(data, Self.file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    /// 其他裝置改過的密碼：更新到這台裝置並重新連線
    private func adoptPasswords() {
        for m in store?.devices ?? [] {
            guard let p = SyncedPasswords.password(for: m.id), p != (try? KeychainStore.password(for: m.id)) else { continue }
            guard (try? KeychainStore.setPassword(p, for: m.id)) != nil else { continue }
            m.reconnect(retryLogin: true)
        }
    }

    // MARK: - 讀寫

    private func readCloud<V>(_ prefix: String, id key: (V) -> UUID) -> [UUID: SyncRecord<V>] {
        var out: [UUID: SyncRecord<V>] = [:]
        for (k, v) in cloud.dictionaryRepresentation where k.hasPrefix(prefix) {
            guard let id = UUID(uuidString: String(k.dropFirst(prefix.count))),
                  let r = decode(SyncRecord<V>.self, v as? Data) else { continue }
            if let c = r.value, key(c) != id { continue }   // 內容與鍵不符：忽略
            out[id] = r
        }
        return out
    }

    private func readMarks() -> MarkRecords {
        var out: MarkRecords = [:]
        for (k, v) in cloud.dictionaryRepresentation where k.hasPrefix(Self.markPrefix) {
            for (key, r) in decode([String: SyncRecord<Bookmark>].self, v as? Data) ?? [:] {
                guard let id = UUID(uuidString: key), r.value == nil || r.value?.id == id else { continue }
                out[id] = r
            }
        }
        return out
    }

    private func readAliases() -> [UUID: UUID] {
        var out: [UUID: UUID] = [:]
        for (k, v) in cloud.dictionaryRepresentation where k.hasPrefix(Self.aliasPrefix) {
            if let a = UUID(uuidString: String(k.dropFirst(Self.aliasPrefix.count))), let b = (v as? String).flatMap(UUID.init) { out[a] = b }
        }
        return out
    }

    private func encode<T: Encodable>(_ v: T) -> Data? {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        return try? e.encode(v)
    }

    private func decode<T: Decodable>(_ t: T.Type, _ d: Data?) -> T? { d.flatMap { try? JSONDecoder().decode(t, from: $0) } }
}
