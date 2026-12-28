import Foundation

/// 錄影書籤：某支攝影機的某個時間，可加備註。
/// 只存在這台 Mac；錄影仍在 DVR 上，DVR 覆寫舊錄影後書籤還在，但無法再播放。
struct Bookmark: Codable, Identifiable, Equatable {
    var id = UUID()
    var camera: CameraRef
    var time: Date
    var note = ""
}

enum BookmarkPersistence {
    private static let file = "bookmarks.json"

    static func load() -> [Bookmark] {
        guard let d = LocalStore.read(file) else { return [] }
        return (try? JSONDecoder().decode([Bookmark].self, from: d)) ?? []
    }

    static func save(_ bookmarks: [Bookmark]) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let d = try? enc.encode(bookmarks) { LocalStore.write(d, file) }
    }
}
