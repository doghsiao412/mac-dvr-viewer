import AppKit
import DVRKit
import Foundation
import Observation

/// App 全域狀態：設備清單、模式、Live 版面、回放選擇、偏好設定。
@Observable
@MainActor
final class AppStore: CloudSyncStore {
    static let maxSlots = CustomView.maxSlots

    private(set) var devices: [DeviceModel] = []
    var mode: ViewMode = .live {
        didSet {
            if mode != oldValue && !loadingUI { carrySelection(from: oldValue) }
            saveUI()
        }
    }

    // Live
    // 目前自訂畫面的工作副本（變更會寫回 customViews）
    var layout: Int = 4 { didSet { syncCustom() } }          // 1 / 4 / 9 / 16
    var slots: [CameraRef?] = Array(repeating: nil, count: AppStore.maxSlots) {
        didSet {
            // 同一支攝影機只能在一格：兩格同時開同一路串流，DVR 會把舊的踢掉，造成兩格輪流斷線
            let d = Self.deduped(slots)
            if d != slots { slots = d }
            syncCustom()
        }
    }

    /// 重複的攝影機只保留第一格（舊版存下的自訂畫面、或其他 Mac 同步來的資料也會整理）
    static func deduped(_ s: [CameraRef?]) -> [CameraRef?] {
        var seen = Set<CameraRef>()
        return s.map { r in
            guard let r else { return nil }
            return seen.insert(r).inserted ? r : nil
        }
    }

    /// 使用者建立的自訂畫面（可新增、移除、命名）
    var customViews: [CustomView] = [] { didSet { saveUI(); if !loadingUI { cloud.localChanged() } } }
    private(set) var customID: UUID?
    var currentCustom: CustomView? { customViews.first { $0.id == customID } }

    private func syncCustom() {
        guard !loadingUI, let i = customViews.firstIndex(where: { $0.id == customID }) else { saveUI(); return }
        if customViews[i].slots != slots || customViews[i].layout != layout {
            // 一次寫入：寫入後可能立刻套用 iCloud 的變更，索引會失效
            var v = customViews[i]
            v.slots = slots
            v.layout = layout
            customViews[i] = v
        }
    }
    var focusedSlot: Int = 0
    var enlargedSlot: Int?
    /// 右鍵「調整位置」：格子晃動、可以拖（見 `ArrangeableGrid`）
    var arrangingTiles = false

    /// 選單列「加入 DVR…」（⌘N）：ContentView 收到後打開新增視窗
    var addDeviceRequested = 0

    /// 選單列對「選取的格子」下的指令（截圖、雲台）：由該格的 VideoTile 執行
    enum TileCommand: Equatable { case snapshot, togglePTZ }
    var tileCommand: (id: UUID, kind: TileCommand)?

    func sendTileCommand(_ k: TileCommand) { tileCommand = (UUID(), k) }

    /// 即時畫面目前選取（或放大中）的格子
    var selectedLiveSlot: Int { enlargedSlot ?? focusedSlot }
    var selectedLiveRef: CameraRef? {
        let s = selectedLiveSlot
        return gridSlots.indices.contains(s) ? gridSlots[s] : nil
    }
    /// 目前模式選取的攝影機（側邊欄反白用）
    var currentRef: CameraRef? { mode == .playback ? playbackRef : selectedLiveRef }

    /// 方向鍵移動選取的格子（分割畫面）
    func moveFocus(dx: Int, dy: Int) {
        guard enlargedSlot == nil else { return }
        let n = max(1, Int(Double(gridLayout).squareRoot()))
        let r = focusedSlot / n, c = focusedSlot % n
        let nr = min(max(r + dy, 0), n - 1), nc = min(max(c + dx, 0), n - 1)
        focusedSlot = nr * n + nc
    }

    /// 開關選取格子的聲音（同時只有一格出聲）
    func toggleAudioForSelected() {
        guard let r = selectedLiveRef else { return }
        audioRef = audioRef == r ? nil : r
    }
    /// 每支攝影機的個別設定（跟著攝影機走，換頁、切 DVR、換自訂畫面都不會套到別支）
    var cameraMainStream: [CameraRef: Bool] = AppStore.loadDict("cameraMainStream") {
        didSet { Self.saveDict(cameraMainStream, "cameraMainStream") }
    }
    var cameraAspect: [CameraRef: VideoAspect] = AppStore.loadDict("cameraAspect") {
        didSet { Self.saveDict(cameraAspect, "cameraAspect") }
    }

    private static func loadDict<V: Codable>(_ key: String) -> [CameraRef: V] {
        guard let d = UserDefaults.standard.data(forKey: key),
              let v = try? JSONDecoder().decode([CameraRef: V].self, from: d) else { return [:] }
        return v
    }
    private static func saveDict<V: Codable>(_ v: [CameraRef: V], _ key: String) {
        if let d = try? JSONEncoder().encode(v) { UserDefaults.standard.set(d, forKey: key) }
    }

    /// 格子目前的畫面比例
    func aspect(slot: Int) -> VideoAspect {
        gridSlots[slot].flatMap { cameraAspect[$0] } ?? .fit
    }

    /// 進階功能（主／子串流選擇等）。一般使用者不需要：App 依實測自動使用最佳設定
    var advancedFeatures: Bool = UserDefaults.standard.bool(forKey: "advancedFeatures") {
        didSet { UserDefaults.standard.set(advancedFeatures, forKey: "advancedFeatures") }
    }

    // Playback
    /// 回放中「選取」的頻道（時間軸、聲音、截圖、下載以此為準）
    var playbackRef: CameraRef? { didSet { saveUI() } }
    /// 多路同步回放：分割數（1 或 4）與各格頻道
    var playbackLayout: Int = (UserDefaults.standard.object(forKey: "playbackLayout") as? Int) ?? 1 {
        didSet { UserDefaults.standard.set(playbackLayout, forKey: "playbackLayout") }
    }
    var playbackSlots: [CameraRef?] = {
        guard let d = UserDefaults.standard.data(forKey: "playbackSlots"),
              let v = try? JSONDecoder().decode([CameraRef?].self, from: d), v.count == 4 else { return [nil, nil, nil, nil] }
        return v
    }() {
        didSet { if let d = try? JSONEncoder().encode(playbackSlots) { UserDefaults.standard.set(d, forKey: "playbackSlots") } }
    }
    var playbackFocus = 0

    /// 回放實際使用的格子（1 分割＝只有 playbackRef）
    var playbackGrid: [CameraRef?] { playbackLayout == 1 ? [playbackRef] : playbackSlots }

    func setPlaybackLayout(_ n: Int) {
        guard n != playbackLayout else { return }
        if n > 1 {
            if playbackSlots.allSatisfy({ $0 == nil }) || !playbackSlots.contains(playbackRef) {
                playbackSlots[0] = playbackRef
                playbackFocus = 0
            } else {
                playbackFocus = playbackSlots.firstIndex(of: playbackRef) ?? 0
            }
        }
        playbackLayout = n
    }

    /// 回放時點左側頻道：放到選取的格子
    func showInPlayback(_ ref: CameraRef) {
        if playbackLayout > 1 {
            if let i = playbackSlots.firstIndex(of: ref) { playbackFocus = i; playbackRef = ref; return }
            playbackSlots[playbackFocus] = ref
        }
        playbackRef = ref
    }

    /// 回放 4 分割：把頻道拖到某一格（已在別格時兩格對調）
    func assignPlayback(_ ref: CameraRef, to i: Int) {
        guard playbackSlots.indices.contains(i) else { return }
        if let j = playbackSlots.firstIndex(of: ref), j != i {
            playbackSlots.swapAt(i, j)
        } else {
            playbackSlots[i] = ref
        }
        focusPlayback(i)
    }

    func focusPlayback(_ i: Int) {
        guard playbackSlots.indices.contains(i) else { return }
        playbackFocus = i
        if let r = playbackSlots[i] { playbackRef = r }
    }

    // MARK: - 書籤

    /// 錄影書籤，只存在這台 Mac（不經 iCloud 同步）
    private(set) var bookmarks: [Bookmark] = BookmarkPersistence.load() { didSet { BookmarkPersistence.save(bookmarks) } }

    /// 看得到的書籤：其他裝置移除 DVR 時書籤先留著，同一台 DVR 加回來又會出現
    var visibleBookmarks: [Bookmark] {
        let ids = Set(devices.map(\.id))
        return bookmarks.filter { ids.contains($0.camera.deviceID) }
    }

    /// 加入書籤；同一支攝影機 1 秒內已經有書籤時不重複加，回傳原本那個
    func addBookmark(_ ref: CameraRef, at time: Date) -> (bookmark: Bookmark, isNew: Bool) {
        if let b = bookmarks.first(where: { $0.camera == ref && abs($0.time.timeIntervalSince(time)) < 1 }) { return (b, false) }
        let b = Bookmark(camera: ref, time: time)
        bookmarks.append(b)
        return (b, true)
    }

    func setBookmarkNote(_ id: UUID, _ note: String) {
        let n = note.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let i = bookmarks.firstIndex(where: { $0.id == id }), bookmarks[i].note != n else { return }
        bookmarks[i].note = n
    }

    func deleteBookmark(_ id: UUID) { bookmarks.removeAll { $0.id == id } }

    func restoreBookmark(_ b: Bookmark) {
        guard !bookmarks.contains(where: { $0.id == b.id }) else { return }
        bookmarks.append(b)
    }

    // 偏好設定
    /// 放大單一畫面時改用主串流（預設開啟；未曾設定過的使用者也套用預設）
    /// 進階功能：分割畫面改用流暢的子串流（省頻寬；預設一律高畫質主串流）
    var gridSubStream: Bool = UserDefaults.standard.bool(forKey: "gridSubStream") {
        didSet { UserDefaults.standard.set(gridSubStream, forKey: "gridSubStream") }
    }
    var useMainStreamWhenEnlarged: Bool = (UserDefaults.standard.object(forKey: "useMainStreamWhenEnlarged") as? Bool) ?? true {
        didSet { UserDefaults.standard.set(useMainStreamWhenEnlarged, forKey: "useMainStreamWhenEnlarged") }
    }

    /// 開啟 App 時回到上次的畫面（即時／回放、哪台 DVR、自訂畫面）
    var restoreLastPosition: Bool = (UserDefaults.standard.object(forKey: "restoreLastPosition") as? Bool) ?? true {
        didSet { UserDefaults.standard.set(restoreLastPosition, forKey: "restoreLastPosition") }
    }

    /// 主視窗出現時（啟動，或關閉視窗後再打開）：一律靜音；不保留位置時回到第一台 DVR 的即時影像
    func mainWindowOpened() {
        audioRef = nil
        guard !restoreLastPosition else { return }
        enlargedSlot = nil
        mode = .live
        if let first = devices.first?.id { liveDeviceID = first }
        dvrPage = 0
        focusedSlot = 0
    }

    /// 全螢幕並隱藏介面（側邊欄、工具列、外框），只留影像
    var immersive = false
    /// 介面實際是否已隱藏：等視窗全螢幕動畫完成後才切換，避免 macOS 版面計算錯誤
    var chromeHidden = false
    /// 視窗正在進出全螢幕的動畫中：這時再切換會被系統忽略，狀態會對不起來
    var fullScreenAnimating = false

    /// 工具列按鈕、選單與 Esc 共用
    func toggleImmersive() {
        guard !fullScreenAnimating else { return }
        immersive.toggle()
    }

    // 提示訊息
    var toast: String?

    // 聲音：即時畫面同時只有一格出聲
    var audioRef: CameraRef?
    var volume: Double = (UserDefaults.standard.object(forKey: "volume") as? Double) ?? 0.8 {
        didSet { UserDefaults.standard.set(volume, forKey: "volume") }
    }

    // 錄影下載
    let exports = ExportManager()
    /// 開始下載時遞增：觸發「飛到右上角」動畫
    var downloadFlight = 0
    /// 動畫落地時遞增：工具列下載按鈕彈跳
    var downloadLanded = 0

    // 側邊欄：已收合的設備（記憶於 UserDefaults）
    var collapsedDevices: Set<UUID> = Set(
        (UserDefaults.standard.stringArray(forKey: "collapsedDevices") ?? []).compactMap(UUID.init)
    ) {
        didSet { UserDefaults.standard.set(collapsedDevices.map(\.uuidString), forKey: "collapsedDevices") }
    }

    func isExpanded(_ id: UUID) -> Bool { !collapsedDevices.contains(id) }

    func setExpanded(_ id: UUID, _ expanded: Bool) {
        if expanded { collapsedDevices.remove(id) } else { collapsedDevices.insert(id) }
    }

    func setAllExpanded(_ expanded: Bool) {
        collapsedDevices = expanded ? [] : Set(devices.map(\.id))
    }

    init() {
        Notifier.shared.activate()
        defer { cloud.attach(self) }
        devices = DevicePersistence.load().map { makeModel($0) }
        loadUI()
        devices.forEach { $0.start() }
    }

    // MARK: - 設備

    func device(_ id: UUID) -> DeviceModel? { devices.first { $0.id == id } }

    func add(_ config: DeviceConfig, password: String) throws {
        try KeychainStore.setPassword(password, for: config.id)
        cloud.passwordChanged(password, for: config.id)
        let m = makeModel(config)
        devices.append(m)
        persistDevices()
        m.start()
        // 第一台設備：自動把前幾個頻道放進 Live 版面
        if slots.allSatisfy({ $0 == nil }) { autoFillSlots(from: m) }
    }

    /// 建立設備模型並接上自動帶入設定的存檔
    private func makeModel(_ c: DeviceConfig) -> DeviceModel {
        let m = DeviceModel(config: c)
        m.onConfigChanged = { [weak self] in self?.persistDevices() }
        return m
    }

    func update(_ config: DeviceConfig, password: String?) throws {
        if let password, !password.isEmpty {
            try KeychainStore.setPassword(password, for: config.id)
            cloud.passwordChanged(password, for: config.id)
        }
        guard let m = device(config.id) else { return }
        m.apply(config)
        if password?.isEmpty == false { m.reconnect(retryLogin: true) }
        persistDevices()
    }

    /// keepPassword：其他裝置同步過來的移除不刪這台的鑰匙圈密碼（DVR 清單救得回來，密碼刪了就救不回來）
    func remove(_ id: UUID, keepPassword: Bool = false) {
        guard let m = device(id) else { return }
        m.stop()
        devices.removeAll { $0.id == id }
        // 鑰匙圈存取可能要等使用者回應授權視窗：放到背景，避免畫面卡住
        if !keepPassword {
            cloud.deviceDeleted(id)
            Task.detached { KeychainStore.deletePassword(for: id) }
            if bookmarks.contains(where: { $0.camera.deviceID == id }) { bookmarks.removeAll { $0.camera.deviceID == id } }
        }
        customViews = customViews.map { v in var v = v; v.remove(device: id); return v }
        slots = slots.map { $0?.deviceID == id ? nil : $0 }
        if playbackRef?.deviceID == id { playbackRef = nil }
        if liveDeviceID == id { liveDeviceID = nil }
        persistDevices()
    }

    func persistDevices() {
        DevicePersistence.save(devices.map(\.config))
        cloud.localChanged()
    }

    // MARK: - 同步

    /// 用 iCloud 與自己的 iPhone、iPad、其他 Mac 同步 DVR 清單、自訂畫面與密碼
    let cloud = CloudSync()

    /// 2.1（68）以前可以用雲端硬碟資料夾同步，已移除。原本有設定、又沒開 iCloud 同步的人提醒一次
    var folderSyncRemoved = false

    /// 主視窗出現後才呼叫：畫面第一次顯示時就要求提醒，macOS 會略過
    func retireFolderSync() {
        let d = UserDefaults.standard
        if d.string(forKey: "syncFolderPath") != nil, !cloud.enabled { folderSyncRemoved = true }
        for k in ["syncFolderPath", "syncMachineID", "syncLastApplied"] { d.removeObject(forKey: k) }
    }

    /// 套用 iCloud 同步的 DVR 清單
    func applySynced(_ configs: [UUID: DeviceConfig], order: [UUID]) {
        // 兩台裝置各自加入的同一台 DVR 併成一台：書籤改指向保留的那台
        let map = cloud.aliases
        if bookmarks.contains(where: { map[$0.camera.deviceID] != nil }) {
            bookmarks = bookmarks.map { b in
                var b = b
                if let id = map[b.camera.deviceID] { b.camera.deviceID = id }
                return b
            }
        }
        let cfgs = Self.ordered(configs, order: order, current: devices.map(\.id))
        guard cfgs != devices.map(\.config) else { return }
        for m in devices where configs[m.id] == nil { remove(m.id, keepPassword: true) }   // 其他裝置移除的 DVR（保留這台的密碼）
        var list: [DeviceModel] = []
        for c in cfgs {
            if let m = device(c.id) {
                if m.config != c { m.apply(c) }
                list.append(m)
            } else {
                // 其他裝置新增的 DVR：沒有開 iCloud 鑰匙圈時沒有密碼，需在「編輯…」輸入一次
                let m = makeModel(c)
                list.append(m)
                m.start()
            }
        }
        devices = list
        DevicePersistence.save(devices.map(\.config))
    }

    /// 套用 iCloud 同步的自訂畫面。攝影機的 DVR 可能還沒同步到：照樣保留（畫面上顯示成空格），之後才接得上
    func applySynced(customViews list: [CustomView]) {
        // 都在其他裝置刪掉了：Mac 至少保留一個空的（不會送上 iCloud）
        let list = list.isEmpty ? [customViews.first { $0.isEmpty } ?? CustomView(name: "自訂畫面")] : list
        guard list != customViews else { return }
        customViews = list
        reloadCustom()
    }

    /// 自訂畫面換過內容後，更新目前顯示的那一個；它被刪掉時改用第一個
    private func reloadCustom() {
        let c = currentCustom ?? customViews[0]
        guard c.id != customID || c.layout != layout || c.slots != slots else { return }
        loadingUI = true
        customID = c.id
        if layout != c.layout { layout = c.layout }
        if slots != c.slots { slots = c.slots }
        loadingUI = false
        if isCustomLive {
            if focusedSlot >= layout { focusedSlot = 0 }
            if let e = enlargedSlot, e >= layout || slots[e] == nil { enlargedSlot = nil }
        }
        saveUI()
    }

    // MARK: - DVR 排序（側邊欄、切換選單與 ⌥⌘1–9 都依此順序）

    /// 把 DVR 移到另一台的前面（拖曳排序）
    func moveDevice(_ id: UUID, before target: UUID) {
        guard id != target, let from = devices.firstIndex(where: { $0.id == id }) else { return }
        let m = devices.remove(at: from)
        let to = devices.firstIndex(where: { $0.id == target }) ?? devices.count
        devices.insert(m, at: to)
        persistDevices()
    }

    /// 超過 DVR 同時連線上限的提示（每台設備每次開啟 App 只提示一次）
    var liveLimitDevice: UUID?
    private var liveLimitNotified: Set<UUID> = []

    func noteLiveLimit(_ id: UUID) {
        guard !liveLimitNotified.contains(id) else { return }
        liveLimitNotified.insert(id)
        liveLimitDevice = id
    }

    /// 「編輯順序」視窗
    var editingDeviceOrder = false

    /// 自訂畫面命名對話框：新增（nil）或重新命名（id）
    enum CustomNameEdit: Equatable { case new, rename(UUID) }
    var customNameEdit: CustomNameEdit?
    var deletingCustom: UUID?

    /// 清單拖曳排序（List.onMove）
    func moveDevices(fromOffsets: IndexSet, toOffset: Int) {
        devices.move(fromOffsets: fromOffsets, toOffset: toOffset)
        persistDevices()
    }

    /// 上移（-1）／下移（+1）
    func moveDevice(_ id: UUID, by offset: Int) {
        guard let i = devices.firstIndex(where: { $0.id == id }) else { return }
        let j = i + offset
        guard devices.indices.contains(j) else { return }
        devices.swapAt(i, j)
        persistDevices()
    }

    func canMoveDevice(_ id: UUID, by offset: Int) -> Bool {
        guard let i = devices.firstIndex(where: { $0.id == id }) else { return false }
        return devices.indices.contains(i + offset)
    }

    func rename(_ ref: CameraRef, to name: String) {
        guard let m = device(ref.deviceID) else { return }
        var c = m.config
        c.channelAliases[ref.channelID] = name.trimmingCharacters(in: .whitespaces).isEmpty ? nil : name
        m.apply(c)
        persistDevices()
    }

    func moveChannel(_ ref: CameraRef, before target: CameraRef) {
        guard ref.deviceID == target.deviceID, let m = device(ref.deviceID) else { return }
        var ids = m.orderedChannels.map(\.id)
        ids.removeAll { $0 == ref.channelID }
        let idx = ids.firstIndex(of: target.channelID) ?? ids.count
        ids.insert(ref.channelID, at: idx)
        var c = m.config
        c.channelOrder = ids
        m.apply(c)
        persistDevices()
    }

    /// 正在重新命名的頻道（側邊欄右鍵、即時畫面右鍵都會設定；對話框在主視窗）
    var renaming: CameraRef?

    // MARK: - 切換 DVR

    /// 即時畫面目前顯示的 DVR（nil＝自訂畫面）。
    /// DVR 畫面：依側邊欄順序顯示該 DVR 的所有頻道，格子內容不能修改。
    /// 自訂畫面：`slots`／`layout`，由使用者從左側自行加入。
    var liveDeviceID: UUID? {
        didSet {
            guard liveDeviceID != oldValue else { return }
            enlargedSlot = nil
            focusedSlot = 0
            dvrPage = 0
            audioRef = nil
            saveUI()
        }
    }

    var isCustomLive: Bool { liveDeviceID == nil }

    /// 目前畫面上的 DVR：即時＝DVR 畫面的設備（自訂畫面為 nil）；回放＝目前回放的設備
    var currentDeviceID: UUID? {
        mode == .playback ? playbackRef?.deviceID : liveDeviceID
    }

    /// DVR 畫面的分割數（可選 1／4／9／16，頻道超過時分頁）與目前頁碼
    var dvrLayout: Int = (UserDefaults.standard.object(forKey: "dvrLayout") as? Int) ?? 16 {
        didSet { UserDefaults.standard.set(dvrLayout, forKey: "dvrLayout") }
    }
    var dvrPage = 0

    private var liveDeviceChannels: [DVRChannel] {
        liveDeviceID.flatMap { device($0) }?.videoChannels ?? []   // 略過空頻道（沒接攝影機）
    }

    /// DVR 畫面的總頁數（自訂畫面為 1）
    var pageCount: Int {
        guard !isCustomLive else { return 1 }
        return max(1, (liveDeviceChannels.count + dvrLayout - 1) / dvrLayout)
    }

    /// 畫面實際顯示的格子與分割數
    var gridSlots: [CameraRef?] {
        guard let id = liveDeviceID else { return slots }
        var r = [CameraRef?](repeating: nil, count: Self.maxSlots)
        let chs = liveDeviceChannels
        let start = min(dvrPage, pageCount - 1) * dvrLayout
        for (i, c) in chs.dropFirst(start).prefix(dvrLayout).enumerated() { r[i] = CameraRef(deviceID: id, channelID: c.id) }
        return r
    }

    var gridLayout: Int { isCustomLive ? layout : dvrLayout }

    /// DVR 畫面換頁（循環）
    func changePage(by offset: Int) {
        guard !isCustomLive, pageCount > 1 else { return }
        enlargedSlot = nil
        focusedSlot = 0
        dvrPage = ((dvrPage + offset) % pageCount + pageCount) % pageCount
    }

    /// 切換到自訂畫面（nil＝上次使用的自訂畫面）
    func switchToCustom(_ id: UUID? = nil) {
        if mode == .playback { mode = .live }
        if let id, id != customID, let v = customViews.first(where: { $0.id == id }) {
            loadingUI = true
            customID = id
            layout = v.layout
            slots = v.slots
            loadingUI = false
            enlargedSlot = nil
            focusedSlot = 0
            audioRef = nil
            saveUI()
        }
        liveDeviceID = nil
    }

    func addCustomView(named name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        let v = CustomView(name: n.isEmpty ? "自訂畫面 \(customViews.count + 1)" : n)
        customViews.append(v)
        switchToCustom(v.id)
    }

    func renameCustomView(_ id: UUID, to name: String) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, let i = customViews.firstIndex(where: { $0.id == id }) else { return }
        customViews[i].name = n
    }

    /// 移除自訂畫面（至少保留一個）
    func deleteCustomView(_ id: UUID) {
        guard customViews.count > 1, let i = customViews.firstIndex(where: { $0.id == id }) else { return }
        customViews.remove(at: i)
        if customID == id {
            let next = customViews[min(i, customViews.count - 1)]
            customID = nil
            if isCustomLive { switchToCustom(next.id) } else {
                loadingUI = true
                customID = next.id; layout = next.layout; slots = next.slots
                loadingUI = false
                saveUI()
            }
        }
    }

    /// 把整個畫面切到另一台 DVR。
    /// 即時：顯示該 DVR 的所有頻道。回放：切到同一個頻道編號（沒有則第一個頻道），日期不變。
    func switchTo(_ id: UUID) {
        guard let target = device(id) else { return }
        if mode == .playback {
            let idx = playbackRef.flatMap { r in device(r.deviceID)?.orderedChannels.firstIndex { $0.id == r.channelID } } ?? 0
            let chs = target.orderedChannels
            if playbackLayout > 1 {
                playbackSlots = playbackSlots.map { r in
                    guard let r, let i = device(r.deviceID)?.orderedChannels.firstIndex(where: { $0.id == r.channelID }),
                          chs.indices.contains(i) else { return nil }
                    return CameraRef(deviceID: id, channelID: chs[i].id)
                }
            }
            if let ch = chs.indices.contains(idx) ? chs[idx] : chs.first {
                playbackRef = CameraRef(deviceID: id, channelID: ch.id)
            } else {
                showToast("「\(target.config.name)」尚未載入頻道")
            }
            return
        }
        liveDeviceID = id
    }

    /// 切到上一台／下一台 DVR（依側邊欄順序）
    func switchDevice(by offset: Int) {
        guard !devices.isEmpty else { return }
        let i = currentDeviceID.flatMap { id in devices.firstIndex { $0.id == id } } ?? (offset > 0 ? -1 : 0)
        let n = devices.count
        switchTo(devices[((i + offset) % n + n) % n].id)
    }

    func name(of ref: CameraRef) -> String {
        device(ref.deviceID)?.displayName(ref.channelID) ?? "頻道"
    }

    // MARK: - Live 版面

    var visibleSlotCount: Int { layout }

    func assign(_ ref: CameraRef, to slot: Int) {
        guard isCustomLive, slot >= 0, slot < Self.maxSlots else { return }
        if let j = slots.firstIndex(of: ref), j != slot {
            // 已經在別格：兩格對調（等於把它移過來），不會出現兩格同一支
            var s = slots
            s.swapAt(j, slot)
            slots = s
            if enlargedSlot == j { enlargedSlot = slot }
        } else {
            slots[slot] = ref
        }
        focusedSlot = slot
    }

    /// 點側邊欄頻道：放到目前選取的格子，並移到下一格
    func showInLive(_ ref: CameraRef) {
        // DVR 畫面：選取該頻道（其他 DVR 的頻道則先切到那台）
        if !isCustomLive {
            if liveDeviceID != ref.deviceID { liveDeviceID = ref.deviceID }
            if let i = liveDeviceChannels.firstIndex(where: { $0.id == ref.channelID }) {
                if dvrPage != i / dvrLayout { enlargedSlot = nil; dvrPage = i / dvrLayout }
                focusedSlot = i % dvrLayout
            }
            return
        }
        if let existing = slots.prefix(layout).firstIndex(of: ref) {
            focusedSlot = existing
            return
        }
        assign(ref, to: min(focusedSlot, layout - 1))
        focusedSlot = (focusedSlot + 1) % layout
    }

    func clear(slot: Int) {
        guard isCustomLive else { return }
        slots[slot] = nil
        if enlargedSlot == slot { enlargedSlot = nil }
    }

    func setLayout(_ n: Int) {
        if !isCustomLive {
            // DVR 畫面：保持目前選取的頻道在新的頁面上
            let index = dvrPage * dvrLayout + focusedSlot
            dvrLayout = n
            dvrPage = index / n
            focusedSlot = index % n
            enlargedSlot = nil
            return
        }
        layout = n
        enlargedSlot = nil
        if focusedSlot >= n { focusedSlot = 0 }
    }

    /// 即時影像與錄影回放互相切換時，帶過去目前選取的攝影機
    private func carrySelection(from old: ViewMode) {
        switch old {
        case .live:
            guard let ref = selectedLiveRef else { return }
            // 4 分割回放的格子都屬於同一台 DVR：換 DVR 時整組換成那台的相同頻道
            if playbackLayout > 1, !playbackSlots.contains(ref),
               let cur = playbackRef?.deviceID, cur != ref.deviceID {
                switchTo(ref.deviceID)
            }
            showInPlayback(ref)
        case .playback:
            guard let ref = playbackRef else { return }
            let wasEnlarged = enlargedSlot != nil
            let slot: Int?
            if isCustomLive {
                // 自訂畫面不自動改動排列：畫面裡有這支才選取它
                slot = slots.prefix(layout).firstIndex(of: ref)
            } else {
                showInLive(ref)
                slot = liveDeviceID == ref.deviceID && gridSlots.indices.contains(focusedSlot)
                    && gridSlots[focusedSlot] == ref ? focusedSlot : nil
            }
            guard let slot else { return }
            focusedSlot = slot
            if wasEnlarged { enlargedSlot = slot }   // 原本放大中：改放大這支
        }
    }

    /// 雙擊側邊欄頻道：直接放大成單一畫面（回放則切到 1 分割）
    func openSingle(_ ref: CameraRef) {
        switch mode {
        case .live:
            showInLive(ref)
            let slot = isCustomLive ? slots.prefix(layout).firstIndex(of: ref) : Optional(focusedSlot)
            if let slot {
                enlargedSlot = slot
                focusedSlot = slot
            }
        case .playback:
            showInPlayback(ref)
            setPlaybackLayout(1)
        }
    }

    func toggleEnlarge(_ slot: Int) {
        enlargedSlot = enlargedSlot == slot ? nil : slot
        focusedSlot = slot
    }

    func autoFillSlots(from m: DeviceModel) {
        Task { @MainActor in
            // 等待頻道載入
            for _ in 0..<40 where m.channels.isEmpty { try? await Task.sleep(for: .milliseconds(250)) }
            let chs = m.videoChannels.prefix(layout)
            for (i, c) in chs.enumerated() where slots[i] == nil {
                slots[i] = CameraRef(deviceID: m.id, channelID: c.id)
            }
        }
    }

    /// 這一格是否使用主串流（預設是；部分 DVR 遠端主串流約 1 fps，可在進階功能改用子串流）
    func wantsMainStream(slot: Int) -> Bool {
        // 預設一律用主串流（高畫質）。進階功能可讓分割畫面改用子串流（流暢），
        // 此時放大單一畫面依設定改用主串流；也可逐支攝影機指定主／子串流，優先於上述規則
        guard advancedFeatures else { return true }
        if let r = gridSlots[slot], let v = cameraMainStream[r] { return v }
        if !gridSubStream { return true }
        return enlargedSlot == slot && useMainStreamWhenEnlarged
    }

    // MARK: - 提示

    func showToast(_ text: String) {
        toast = text
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            if toast == text { toast = nil }
        }
    }

    // MARK: - 視窗／版面記憶

    private struct UIState: Codable {
        var mode: ViewMode
        var layout: Int
        var slots: [CameraRef?]
        var playbackRef: CameraRef?
        var liveDeviceID: UUID?
        var customViews: [CustomView]?
        var customID: UUID?
    }

    private var loadingUI = false

    private func saveUI() {
        guard !loadingUI else { return }
        let s = UIState(mode: mode, layout: layout, slots: slots, playbackRef: playbackRef, liveDeviceID: liveDeviceID,
                        customViews: customViews, customID: customID)
        if let d = try? JSONEncoder().encode(s) { UserDefaults.standard.set(d, forKey: "uiState") }
    }

    private func loadUI() {
        loadingUI = true
        defer {
            // 舊版只有一個自訂畫面：搬成第一個自訂畫面
            if customViews.isEmpty { customViews = [CustomView(name: "自訂畫面", layout: layout, slots: slots)] }
            if currentCustom == nil, let f = customViews.first { customID = f.id; layout = f.layout; slots = f.slots }
            loadingUI = false
            saveUI()
        }
        guard let d = UserDefaults.standard.data(forKey: "uiState"),
              let s = try? JSONDecoder().decode(UIState.self, from: d) else { return }
        mode = s.mode
        layout = [1, 4, 9, 16].contains(s.layout) ? s.layout : 4
        var sl = s.slots
        if sl.count < Self.maxSlots { sl += Array(repeating: nil, count: Self.maxSlots - sl.count) }
        let ids = Set(devices.map(\.id))
        slots = Array(sl.prefix(Self.maxSlots)).map { r in r.flatMap { ids.contains($0.deviceID) ? $0 : nil } }
        playbackRef = s.playbackRef.flatMap { ids.contains($0.deviceID) ? $0 : nil }
        liveDeviceID = s.liveDeviceID.flatMap { ids.contains($0) ? $0 : nil }
        if let cv = s.customViews, !cv.isEmpty {
            customViews = cv.map { v in
                var v = v
                if v.slots.count < Self.maxSlots { v.slots += Array(repeating: nil, count: Self.maxSlots - v.slots.count) }
                v.slots = v.slots.map { r in r.flatMap { ids.contains($0.deviceID) ? $0 : nil } }
                return v
            }
            customID = s.customID
            if let c = currentCustom { layout = c.layout; slots = c.slots }
        }
    }

    // MARK: - 截圖

    /// 使用者自選的截圖資料夾（設定頁「選擇…」；空字串＝預設）
    static let snapshotFolderKey = "snapshotFolderPath"

    static var defaultSnapshotFolder: URL {
        FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0]
            .appending(path: "DVR Viewer", directoryHint: .isDirectory)
    }

    /// 截圖資料夾：自選的資料夾存在（例如外接硬碟有接上）就用它，否則用預設的「圖片／DVR Viewer」
    static var snapshotFolder: URL {
        let fm = FileManager.default
        if let p = UserDefaults.standard.string(forKey: snapshotFolderKey), !p.isEmpty {
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue, fm.isWritableFile(atPath: p) {
                return URL(fileURLWithPath: p, isDirectory: true)
            }
        }
        let dir = defaultSnapshotFolder
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func saveSnapshot(_ pb: CVPixelBuffer?, name: String, time: Date?, timeZone: TimeZone = .current) {
        guard let pb else { showToast("目前沒有畫面可截圖"); return }
        let f = DateFormatter()
        f.timeZone = timeZone   // 檔名時間與錄影畫面上的時間一致（DVR 時區）
        f.dateFormat = "yyyyMMdd-HHmmss"
        let safe = name.replacingOccurrences(of: "/", with: "-")
        let url = Self.snapshotFolder.appending(path: "\(safe)-\(f.string(from: time ?? Date())).jpg")
        do {
            try Snapshot.writeJPEG(pb, to: url)
            showToast("已儲存截圖：\(url.lastPathComponent)")
        } catch {
            showToast("截圖失敗：\(error.localizedDescription)")
        }
    }
}
