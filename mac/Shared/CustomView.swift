import Foundation

/// 使用者自選攝影機的分割畫面，可以混放不同 DVR。Mac、iPhone、iPad 共用同一種格式，
/// 經 iCloud（`CloudSync`）共用。
///
/// Mac 是固定位置的格子（可以留空格）；iPhone 依順序排，不留空格。
struct CustomView: Codable, Identifiable, Equatable {
    static let maxSlots = 16
    static let layouts = [1, 4, 9, 16]

    var id = UUID()
    var name: String
    /// Mac 的分割數。超過的格子保留內容但不顯示
    var layout: Int = 4
    var slots: [CameraRef?] = Array(repeating: nil, count: maxSlots)

    /// 沒有放任何攝影機（Mac 至少保留一個自訂畫面，可能是空的）
    var isEmpty: Bool { slots.allSatisfy { $0 == nil } }

    /// 畫面上看得到的攝影機，依格子順序
    var cameras: [CameraRef] { slots.prefix(layout).compactMap { $0 } }

    /// 換成這些攝影機（依順序從第一格排起）。放不下時加大 Mac 的分割數；
    /// Mac 縮小分割數時藏起來的格子仍保留。內容相同時不動，免得打亂 Mac 上的位置
    mutating func setCameras(_ list: [CameraRef]) {
        guard list != cameras else { return }
        let list = Array(list.prefix(Self.maxSlots))
        layout = Self.layouts.first { $0 >= max(list.count, layout) } ?? Self.maxSlots
        let hidden = slots.dropFirst(layout).map { r in r.flatMap { list.contains($0) ? nil : $0 } }
        slots = list + Array(repeating: nil, count: layout - list.count) + hidden
        normalize()
    }

    /// 只調整順序：依新順序填回這些攝影機原本佔用的格子。空格（Mac 刻意留的）、藏起來的格子，
    /// 以及不在清單裡的攝影機（DVR 還沒同步到這台裝置）都留在原位。
    /// 攝影機和現在的內容對不上（排的時候其他裝置改過）時不動，回傳 false
    mutating func reorder(_ list: [CameraRef]) -> Bool {
        let set = Set(list)
        let places = slots.indices.prefix(layout).filter { i in slots[i].map(set.contains) ?? false }
        guard set.count == list.count, places.count == list.count else { return false }
        for (i, ref) in zip(places, list) { slots[i] = ref }
        return true
    }

    /// DVR 刪除後，把它的攝影機拿掉
    mutating func remove(device id: UUID) {
        slots = slots.map { $0?.deviceID == id ? nil : $0 }
    }

    /// 兩台裝置各自加入的同一台 DVR 併成一台後，改指向保留的那台
    mutating func redirect(_ map: [UUID: UUID]) {
        slots = slots.map { r in
            guard var r, let id = map[r.deviceID] else { return r }
            r.deviceID = id
            return r
        }
        normalize()
    }

    /// 整理讀進來的資料：格數固定、分割數有效、同一支攝影機只留第一格
    /// （兩格同時開同一路串流，DVR 會把舊的踢掉，造成兩格輪流斷線）
    mutating func normalize() {
        if !Self.layouts.contains(layout) { layout = 4 }
        var seen = Set<CameraRef>()
        slots = slots.prefix(Self.maxSlots).map { r in r.flatMap { seen.insert($0).inserted ? $0 : nil } }
        slots += Array(repeating: nil, count: Self.maxSlots - slots.count)
    }

    func normalized() -> CustomView {
        var v = self
        v.normalize()
        return v
    }
}

/// iPhone／iPad／Apple TV 的自訂畫面存檔（Mac 存在 `uiState`）
enum CustomViewPersistence {
    private static let file = "custom-views.json"

    static func load() -> [CustomView] {
        guard let d = LocalStore.read(file) else { return [] }
        return ((try? JSONDecoder().decode([CustomView].self, from: d)) ?? []).map { $0.normalized() }
    }

    static func save(_ views: [CustomView]) {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        if let d = try? enc.encode(views) { LocalStore.write(d, file) }
    }
}
