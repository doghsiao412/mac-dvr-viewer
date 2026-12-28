import DVRKit
import Foundation
import Observation

/// 錄影書籤：某支攝影機的某個時間，可加備註。Mac、iPhone、iPad、Apple TV 共用，經 iCloud（`CloudSync`）同步。
/// 只記時間；錄影仍在 DVR 上，DVR 覆寫舊錄影後書籤還在，但無法再播放。
struct Bookmark: Codable, Identifiable, Hashable {
    var id = UUID()
    var camera: CameraRef
    var time: Date
    var note = ""
}

/// 一天的書籤（清單的一個段落）
struct BookmarkDay: Identifiable {
    let id: String
    var items: [Bookmark]
}

/// 這台裝置上的書籤。存在 `bookmarks.json`（Apple TV 在 UserDefaults，見 `LocalStore`）
@Observable
@MainActor
final class BookmarkStore {
    /// 上限：iCloud 鍵值儲存共 1 MB、Apple TV 的 UserDefaults 約 500 KB，還要放 DVR 與自訂畫面
    static let limit = 500, noteLimit = 100
    private static let file = "bookmarks.json"

    private(set) var list: [Bookmark]
    /// 這台裝置上有變更（送去同步）
    @ObservationIgnored var onChanged: () -> Void = {}

    enum Added {
        case new(Bookmark)
        /// 同一支攝影機 1 秒內已經有書籤，不重複加
        case existing(Bookmark)
        case full

        var bookmark: Bookmark? {
            switch self {
            case .new(let b), .existing(let b): b
            case .full: nil
            }
        }
    }

    init() {
        list = LocalStore.read(Self.file).flatMap { try? JSONDecoder().decode([Bookmark].self, from: $0) } ?? []
    }

    func add(_ ref: CameraRef, at time: Date) -> Added {
        if let b = list.first(where: { $0.camera == ref && abs($0.time.timeIntervalSince(time)) < 1 }) { return .existing(b) }
        guard list.count < Self.limit else { return .full }
        let b = Bookmark(camera: ref, time: time)
        list.append(b)
        changed()
        return .new(b)
    }

    func setNote(_ id: UUID, _ note: String) {
        let n = String(note.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Self.noteLimit))
        guard let i = list.firstIndex(where: { $0.id == id }), list[i].note != n else { return }
        list[i].note = n
        changed()
    }

    func delete(_ id: UUID) {
        guard list.contains(where: { $0.id == id }) else { return }
        list.removeAll { $0.id == id }
        changed()
    }

    func restore(_ b: Bookmark) {
        guard !list.contains(where: { $0.id == b.id }) else { return }
        list.append(b)
        changed()
    }

    func contains(device id: UUID) -> Bool { list.contains { $0.camera.deviceID == id } }

    /// 使用者自己移除 DVR 時呼叫。其他裝置同步過來的移除不呼叫：那台會把書籤的刪除一起同步過來
    func remove(device id: UUID) {
        guard contains(device: id) else { return }
        list.removeAll { $0.camera.deviceID == id }
        changed()
    }

    /// 某支攝影機的書籤時間（畫在時間軸上）
    func times(of ref: CameraRef?) -> [Date] { list.filter { $0.camera == ref }.map(\.time) }

    /// 套用同步後的書籤
    func applySynced(_ new: [Bookmark]) {
        let new = new.sorted { ($0.time, $0.id.uuidString) < ($1.time, $1.id.uuidString) }
        guard new != list else { return }
        list = new
        save()
    }

    private func changed() {
        save()
        onChanged()
    }

    private func save() {
        let e = JSONEncoder()
        e.outputFormatting = .sortedKeys
        if let d = try? e.encode(list) { LocalStore.write(d, Self.file) }
    }
}

// MARK: - 顯示

extension CloudSyncStore {
    /// 看得到的書籤，新的在上面。這台裝置沒有的 DVR（其他裝置移除，或還沒同步到）先不顯示，資料保留
    func visibleBookmarks(only ref: CameraRef? = nil) -> [Bookmark] {
        let ids = Set(devices.map(\.id))
        return bookmarks.list.filter { ids.contains($0.camera.deviceID) && (ref == nil || $0.camera == ref) }.sorted { $0.time > $1.time }
    }

    /// 依 DVR 當地的日期分組
    func bookmarkDays(_ list: [Bookmark]) -> [BookmarkDay] {
        var out: [BookmarkDay] = []
        for b in list {
            let title = b.time.formatted(.dateTime.year().month().day().weekday().inZone(bookmarkZone(b)))
            if let i = out.firstIndex(where: { $0.id == title }) { out[i].items.append(b) } else { out.append(BookmarkDay(id: title, items: [b])) }
        }
        return out
    }

    private func bookmarkZone(_ b: Bookmark) -> TimeZone {
        (devices.first { $0.id == b.camera.deviceID }?.timeZone ?? .device).timeZone(for: b.time)
    }

    /// 書籤的時間（DVR 當地）。先轉成文字再顯示：`Text(_:format:)` 的時區取自環境（目前回放的 DVR），其他 DVR 的書籤會顯示錯
    func timeText(_ b: Bookmark) -> String { b.time.formatted(.dateTime.hour().minute().second().inZone(bookmarkZone(b))) }

    /// 攝影機名稱；有多台 DVR 時加上是哪一台
    func cameraText(_ b: Bookmark) -> String {
        guard let d = devices.first(where: { $0.id == b.camera.deviceID }) else { return "頻道" }
        let n = d.displayName(b.camera.channelID)
        return devices.count > 1 ? "\(n)・\(d.config.name)" : n
    }

    /// 按下「加入書籤」後的提示
    func message(_ r: BookmarkStore.Added) -> String {
        switch r {
        case .new(let b): "已加入書籤：\(timeText(b))"
        case .existing(let b): "這個時間已經有書籤：\(timeText(b))"
        case .full: "書籤已達 \(BookmarkStore.limit) 筆上限，請先刪除不需要的"
        }
    }
}

extension Bookmark {
    /// 這段錄影還在不在 DVR 上（前後放寬 5 秒：DVR 切換錄影檔時會有空隙）
    func isCovered(by ranges: [DVRConnection.RecordRange]) -> Bool {
        ranges.contains { $0.start.addingTimeInterval(-5) <= time && time < $0.end.addingTimeInterval(5) }
    }

    static let missingText = "DVR 上已經沒有這個書籤的錄影"
}

extension [DVRConnection.RecordRange] {
    /// 某個時間可以從哪裡開始播：有錄影就是那一秒，沒有就是最接近的一段（往後的從開頭、往前的從結束前 10 秒）。
    /// 差幾秒以內（兩段錄影之間的小空隙）算同一個時間。沒有任何錄影時為 nil
    func playable(near t: Date) -> (time: Date, exact: Bool)? {
        if contains(where: { $0.start <= t && t < $0.end }) { return (t, true) }
        let next = filter { $0.start > t }.min { $0.start < $1.start }
        let previous = filter { $0.end <= t }.max { $0.end < $1.end }
        if let next, previous.map({ next.start.timeIntervalSince(t) <= t.timeIntervalSince($0.end) }) ?? true {
            return (next.start, next.start.timeIntervalSince(t) <= 5)
        }
        return previous.map { (Swift.max($0.start, $0.end.addingTimeInterval(-10)), false) }
    }
}
