import DVRKit
import Foundation
import Observation

/// 用 iCloud 在自己的 iPhone 之間同步 DVR 清單（預設關閉，在設定頁開啟）。
///
/// - 設定（名稱、位址、Port、帳號、頻道名稱與順序、DVR 順序）：iCloud 鍵值儲存，每台 DVR 一筆，
///   以 `SyncMerge` 逐台合併，兩支手機改不同的 DVR 不會互相蓋掉
/// - 密碼：iCloud 鑰匙圈（`SyncedPasswords`），不放進鍵值儲存
@Observable
@MainActor
final class CloudSync {
    typealias Records = [UUID: SyncRecord<DeviceConfig>]

    private(set) var enabled = UserDefaults.standard.bool(forKey: enabledKey)
    private(set) var lastReceived = UserDefaults.standard.object(forKey: receivedKey) as? Date
    /// 同步自動停止的原因（顯示在設定頁）
    private(set) var notice: String?

    @ObservationIgnored private weak var store: PhoneStore?
    @ObservationIgnored private var records: Records = [:]
    @ObservationIgnored private var order = Order(modified: .distantPast, ids: [])
    @ObservationIgnored private var applying = false
    @ObservationIgnored private var observer: NSObjectProtocol?
    private var cloud: NSUbiquitousKeyValueStore { .default }

    private struct Order: Codable, Equatable { var modified: Date; var ids: [UUID] }
    private struct Saved: Codable { var records: Records; var order: Order }

    private static let enabledKey = "cloudSync.enabled", enabledAtKey = "cloudSync.enabledAt", receivedKey = "cloudSync.lastReceived"
    private static let devicePrefix = "device.", orderKey = "order", clearedKey = "clearedAt"
    private static var fileURL: URL { DevicePersistence.url.deletingLastPathComponent().appending(path: "cloud-sync.json") }

    // MARK: - 開始

    func attach(_ store: PhoneStore) {
        self.store = store
        guard enabled else { return }
        if let d = try? Data(contentsOf: Self.fileURL), let s = try? JSONDecoder().decode(Saved.self, from: d) {
            records = s.records
            order = s.order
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
    }

    private func begin() {
        KeychainStore.setFallback { SyncedPasswords.password(for: $0) }
        if observer == nil {
            observer = NotificationCenter.default.addObserver(
                forName: NSUbiquitousKeyValueStore.didChangeExternallyNotification, object: cloud, queue: .main) { [weak self] n in
                let reason = n.userInfo?[NSUbiquitousKeyValueStoreChangeReasonKey] as? Int
                MainActor.assumeIsolated { self?.changedExternally(reason) }
            }
        }
        cloud.synchronize()
        reconcile()
    }

    private func end() {
        enabled = false
        UserDefaults.standard.set(false, forKey: Self.enabledKey)
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
        KeychainStore.setFallback(nil)
        records = [:]
        try? FileManager.default.removeItem(at: Self.fileURL)
    }

    // MARK: - 使用者操作

    func enable() {
        guard !enabled else { return }
        enabled = true
        notice = nil
        UserDefaults.standard.set(true, forKey: Self.enabledKey)
        UserDefaults.standard.set(Date(), forKey: Self.enabledAtKey)
        // 這支手機已有的密碼放進 iCloud 鑰匙圈；那裡已有的不覆蓋
        for id in store?.devices.map(\.id) ?? [] where SyncedPasswords.password(for: id) == nil {
            if let p = try? KeychainStore.password(for: id) { SyncedPasswords.set(p, for: id) }
        }
        seed()
        begin()
    }

    /// 只停止這支手機的同步；手機上的 DVR 與 iCloud 裡的資料都保留
    func disable() { end() }

    /// 刪除 iCloud 上的設定與密碼，並停止所有手機的同步（各手機自己的 DVR 保留）
    func deleteCloudData() {
        for k in cloud.dictionaryRepresentation.keys where k.hasPrefix(Self.devicePrefix) || k == Self.orderKey { cloud.removeObject(forKey: k) }
        cloud.set(Date().timeIntervalSince1970, forKey: Self.clearedKey)
        cloud.synchronize()
        // 先確認每台的密碼都在本機，再刪除 iCloud 鑰匙圈的
        for id in store?.devices.map(\.id) ?? [] { _ = try? KeychainStore.password(for: id) }
        end()
        SyncedPasswords.deleteAll()
    }

    // MARK: - 本機變更

    /// DVR 清單有任何變更時由 `PhoneStore` 呼叫
    func localChanged() {
        guard enabled, !applying, let store else { return }
        let now = Date()
        records = SyncMerge.update(records, with: store.configsByID, now: now)
        let ids = store.devices.map(\.id)
        if ids != order.ids { order = Order(modified: now, ids: ids) }
        reconcile()
    }

    func passwordChanged(_ password: String, for id: UUID) {
        guard enabled else { return }
        // 寫不進去時刪掉舊的，否則下次會把舊密碼當成其他手機改的而蓋回來
        if !SyncedPasswords.set(password, for: id) { SyncedPasswords.delete(id) }
    }

    func deviceDeleted(_ id: UUID) {
        if enabled { SyncedPasswords.delete(id) }
    }

    /// 回到前景：要求 iCloud 更新，並套用其他手機改過的密碼（鑰匙圈沒有變更通知）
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
            // 換了 Apple 帳號：不把這支手機的 DVR 送進另一個帳號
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

    /// 合併本機與 iCloud：結果套用到這支手機，並把 iCloud 缺少或較舊的寫回去
    private func reconcile() {
        guard enabled, let store else { return }
        // 其他手機按了「刪除 iCloud 上的資料」：這支也停止，不要再把資料送上去
        let enabledAt = UserDefaults.standard.object(forKey: Self.enabledAtKey) as? Date ?? .distantPast
        if cloud.double(forKey: Self.clearedKey) > enabledAt.timeIntervalSince1970 {
            end()
            notice = "iCloud 上的資料已從另一支手機刪除，同步已停止。這支手機的 DVR 仍保留。"
            return
        }
        let remote = readCloud()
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

        records = merged
        applying = true
        store.applySynced(merged.compactMapValues(\.value), order: order.ids)
        applying = false

        for (id, r) in merged where remote[id] != r { cloud.set(encode(r), forKey: Self.devicePrefix + id.uuidString) }
        for id in remote.keys where merged[id] == nil { cloud.removeObject(forKey: Self.devicePrefix + id.uuidString) }
        if remoteOrder == nil || order.modified > remoteOrder!.modified { cloud.set(encode(order), forKey: Self.orderKey) }
        if let data = encode(Saved(records: records, order: order)) {
            try? data.write(to: Self.fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    /// 其他手機改過的密碼：更新到這支手機並重新連線
    private func adoptPasswords() {
        for m in store?.devices ?? [] {
            guard let p = SyncedPasswords.password(for: m.id), p != (try? KeychainStore.password(for: m.id)) else { continue }
            guard (try? KeychainStore.setPassword(p, for: m.id)) != nil else { continue }
            m.reconnect(retryLogin: true)
        }
    }

    // MARK: - 讀寫

    private func readCloud() -> Records {
        var out: Records = [:]
        for (k, v) in cloud.dictionaryRepresentation where k.hasPrefix(Self.devicePrefix) {
            guard let id = UUID(uuidString: String(k.dropFirst(Self.devicePrefix.count))),
                  let r = decode(SyncRecord<DeviceConfig>.self, v as? Data) else { continue }
            if let c = r.value, c.id != id { continue }   // 內容與鍵不符：忽略
            out[id] = r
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
