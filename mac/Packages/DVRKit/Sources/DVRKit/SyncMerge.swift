import Foundation

/// 一個項目（例如一台 DVR）在多台裝置之間同步的紀錄。`value` 為 nil 表示已刪除（刪除也要傳給其他裝置）。
public struct SyncRecord<Value: Codable & Equatable & Sendable>: Codable, Equatable, Sendable {
    public var modified: Date
    /// 第一次建立的時間；兩台裝置各自加入同一台設備時，保留較早的那筆
    public var created: Date
    public var value: Value?

    public init(modified: Date, created: Date, value: Value?) {
        self.modified = modified
        self.created = created
        self.value = value
    }
}

/// 多台裝置的設定合併規則（純邏輯，不碰網路與儲存）：逐項目以最後修改的為準。
///
/// 合併結果與順序、次數無關（A 合 B 與 B 合 A 相同），所以不管同步通知何時到、到幾次，每台裝置最後都一致。
public enum SyncMerge {
    /// 剛開啟同步時本機項目用的修改時間：雲端有同一個項目時一律以雲端為準
    public static let initialStamp = Date(timeIntervalSince1970: 1)

    /// 把本機目前的內容反映到紀錄：新增或改過的更新時間，不見的標為刪除。沒有改變的不動。
    public static func update<V>(_ records: [UUID: SyncRecord<V>], with items: [UUID: V], now: Date) -> [UUID: SyncRecord<V>] {
        var out = records
        for (id, v) in items where records[id]?.value != v {
            out[id] = SyncRecord(modified: next(after: records[id], now), created: records[id]?.created ?? now, value: v)
        }
        for (id, r) in records where r.value != nil && items[id] == nil {
            out[id] = SyncRecord(modified: next(after: r, now), created: r.created, value: nil)
        }
        return out
    }

    /// 本機時鐘比其他裝置慢時，新的修改仍要排在已知的紀錄之後
    private static func next<V>(after r: SyncRecord<V>?, _ now: Date) -> Date {
        guard let r else { return now }
        return max(now, r.modified.addingTimeInterval(0.001))
    }

    public static func merge<V>(_ a: [UUID: SyncRecord<V>], _ b: [UUID: SyncRecord<V>]) -> [UUID: SyncRecord<V>] {
        a.merging(b) { x, y in wins(x, over: y) ? x : y }
    }

    private static func wins<V>(_ x: SyncRecord<V>, over y: SyncRecord<V>) -> Bool {
        if x.modified != y.modified { return x.modified > y.modified }
        if (x.value == nil) != (y.value == nil) { return x.value == nil }   // 同時：刪除優先
        if x.created != y.created { return x.created < y.created }
        return encoded(x) >= encoded(y)   // 完全同時改成不同內容：固定選其中一個，每台結果相同
    }

    private static func encoded<V>(_ r: SyncRecord<V>) -> String {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        return (try? e.encode(r)).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    /// 兩台裝置各自加入了同一台設備（key 相同、ID 不同）：保留最早建立的，其他標為刪除。
    /// 回傳被取代的 ID → 保留的 ID（密碼等另外存放的資料要跟著搬）。
    public static func removingDuplicates<V>(_ records: [UUID: SyncRecord<V>], now: Date, key: (V) -> String)
        -> (records: [UUID: SyncRecord<V>], replaced: [UUID: UUID])
    {
        var out = records, replaced: [UUID: UUID] = [:]
        let live = records.compactMap { id, r in r.value.map { (id: id, record: r, key: key($0)) } }
        for (_, group) in Dictionary(grouping: live, by: \.key) where group.count > 1 {
            let sorted = group.sorted {
                $0.record.created != $1.record.created ? $0.record.created < $1.record.created : $0.id.uuidString < $1.id.uuidString
            }
            for g in sorted.dropFirst() {
                out[g.id] = SyncRecord(modified: next(after: g.record, now), created: g.record.created, value: nil)
                replaced[g.id] = sorted[0].id
            }
        }
        return (out, replaced)
    }

    /// 改寫項目內容（例如指向的 DVR 併成另一台）；有改變的才更新時間
    public static func rewriting<V>(_ records: [UUID: SyncRecord<V>], now: Date, _ change: (V) -> V) -> [UUID: SyncRecord<V>] {
        records.mapValues { r in
            guard let v = r.value else { return r }
            let n = change(v)
            return n == v ? r : SyncRecord(modified: next(after: r, now), created: r.created, value: n)
        }
    }

    /// 把「被取代的 ID → 保留的 ID」連續的取代（A→B、B→C）攤平成直接指向最後那個
    public static func resolved(_ replaced: [UUID: UUID]) -> [UUID: UUID] {
        var out: [UUID: UUID] = [:]
        for (old, first) in replaced {
            var id = first, seen: Set<UUID> = [old]
            while let n = replaced[id], seen.insert(id).inserted { id = n }
            if id != old { out[old] = id }
        }
        return out
    }

    /// 項目的排列：先照同步的順序，再照這台目前的順序，都沒有的依建立時間排在後面
    public static func arranged<V>(_ records: [UUID: SyncRecord<V>], order: [UUID], current: [UUID]) -> [V] {
        var seen = Set<UUID>()
        let live = records.filter { $0.value.value != nil }
        let known = (order + current).filter { live[$0] != nil && seen.insert($0).inserted }
        let rest = live.filter { !seen.contains($0.key) }
            .sorted { ($0.value.created, $0.key.uuidString) < ($1.value.created, $1.key.uuidString) }.map(\.key)
        return (known + rest).compactMap { live[$0]?.value }
    }

    /// 數量多的項目（書籤）分成 16 組，每組存成一個鍵：iCloud 鍵值儲存最多 1024 個鍵，不能一筆占一個
    public static func shards<V>(_ records: [UUID: SyncRecord<V>]) -> [String: [UUID: SyncRecord<V>]] {
        records.reduce(into: [:]) { $0[String($1.key.uuidString.lowercased().prefix(1)), default: [:]][$1.key] = $1.value }
    }

    /// 清掉很久以前的刪除紀錄（同步空間有限）
    public static func pruning<V>(_ records: [UUID: SyncRecord<V>], deletedBefore date: Date) -> [UUID: SyncRecord<V>] {
        records.filter { $0.value.value != nil || $0.value.modified >= date }
    }
}
