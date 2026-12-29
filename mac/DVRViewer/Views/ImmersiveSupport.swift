import AppKit
import DVRKit
import SwiftUI

/// 取得 SwiftUI 畫面所在的 NSWindow（全螢幕切換用）
struct WindowReader: NSViewRepresentable {
    let onWindow: (NSWindow?) -> Void

    func makeNSView(context: Context) -> NSView {
        let v = NSView()
        DispatchQueue.main.async { onWindow(v.window) }
        return v
    }

    func updateNSView(_ v: NSView, context: Context) {
        DispatchQueue.main.async { onWindow(v.window) }
    }
}

extension NSView {
    /// `NavigationSplitView` 背後的分割視窗
    var firstSplitView: NSSplitView? {
        if let s = self as? NSSplitView { return s }
        for v in subviews { if let s = v.firstSplitView { return s } }
        return nil
    }
}

extension NSSplitView {
    var isSidebarCollapsed: Bool {
        (delegate as? NSSplitViewController)?.splitViewItems.first?.isCollapsed ?? false
    }
}

/// 滑鼠靜止一段時間後隱藏（全螢幕時的回放控制列、游標）
@MainActor
@Observable
final class IdleHider {
    private(set) var visible = true
    /// 滑鼠停在控制列上時不隱藏
    var pinned = false { didSet { if pinned { show() } else { poke() } } }
    private var task: Task<Void, Never>?
    let delay: Duration

    init(delay: Duration = .seconds(3)) { self.delay = delay }

    /// 滑鼠移動：顯示並重新計時
    func poke() {
        visible = true
        task?.cancel()
        guard !pinned else { return }
        task = Task { [weak self, delay] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self, !self.pinned else { return }
            self.visible = false
            NSCursor.setHiddenUntilMouseMoves(true)
        }
    }

    func show() {
        task?.cancel()
        visible = true
    }

    func stop() {
        task?.cancel()
        visible = true
    }
}

#if DEBUG
/// 版面自動測試（只在 Debug 版、設定環境變數 DVRVIEWER_UITEST=<輸出資料夾> 時啟用）：
/// 不開影像串流，自動進出全螢幕數次，記錄版面座標並截取本 App 視窗（不需螢幕錄製權限）。
@MainActor
enum UITestHarness {
    static let outputDir = ProcessInfo.processInfo.environment["DVRVIEWER_UITEST"]
    static var enabled: Bool { outputDir != nil }
    /// 回放重新開始的次數（換位置不應增加）
    static var playbackStarts = 0
    /// zoom 情境：最後一次縮放的結果與變更次數
    static var zoom = VideoZoom()
    static var zoomChanges = 0
    static var badge = CGRect.zero
    static var openCamera: ((CameraRef) -> Void)?
    /// arrange、auto、jump、pick、zoom 情境連模擬 DVR 播放影像，其他情境不開串流
    static var streams: Bool { !enabled || ["arrange", "auto", "jump", "pick", "zoom"].contains(scene) }
    /// 分割畫面目前的實際位置（截圖當下直接讀；用 GeometryReader 回報會停在全螢幕動畫途中的舊座標）
    static var gridFrame: CGRect {
        guard let v = probe, let c = v.window?.contentView else { return .zero }
        let f = v.convert(v.bounds, to: c)
        return c.isFlipped ? f : CGRect(x: f.minX, y: c.bounds.height - f.maxY, width: f.width, height: f.height)
    }
    private static weak var probe: NSView?

    struct GridProbe: NSViewRepresentable {
        func makeNSView(context: Context) -> NSView { let v = NSView(); UITestHarness.probe = v; return v }
        func updateNSView(_ v: NSView, context: Context) {}
    }

    /// DVRVIEWER_UITEST_SCENE=transcript：回放頁並開啟逐字稿面板（只截圖，不進全螢幕）；discover：新增 DVR 視窗自動搜尋區網；sheet：開啟時的提醒；arrange：右鍵「調整位置」後拖曳、auto：自動分割、jump：輸入時間跳轉（要先有模擬 DVR）
    static let scene = ProcessInfo.processInfo.environment["DVRVIEWER_UITEST_SCENE"]
    private static var started = false

    /// 工具列上的全螢幕按鈕（名稱是「全螢幕」或「離開全螢幕」）
    private static func fullScreenItem(_ window: NSWindow) -> NSToolbarItem? {
        window.toolbar?.items.first { $0.label.hasSuffix("全螢幕") }
    }

    /// 對按鈕中央送出滑鼠點擊（全螢幕時工具列在另一個系統視窗裡）
    private static func click(_ item: NSToolbarItem) -> Bool {
        guard let v = item.view, let w = v.window else { return false }
        let p = v.convert(NSPoint(x: v.bounds.midX, y: v.bounds.midY), to: nil)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                             windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else { return false }
            NSApp.postEvent(e, atStart: false)
        }
        return true
    }

    /// 截取自己的視窗（含影像）。截自己的視窗不需要螢幕錄製權限
    private static func capture(_ window: NSWindow, _ name: String) {
        typealias Fn = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
        guard let dir = outputDir, let p = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImage"),
              let img = unsafeBitCast(p, to: Fn.self)(.null, 1 << 3, UInt32(window.windowNumber), 1)?.takeRetainedValue() else { return }
        try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?
            .write(to: URL(fileURLWithPath: dir).appending(path: "\(name).png"))
    }

    private static func mouse(_ type: NSEvent.EventType, _ window: NSWindow, _ p: CGPoint) {
        guard let c = window.contentView else { return }
        let q = CGPoint(x: p.x, y: c.bounds.height - p.y)
        if let e = NSEvent.mouseEvent(with: type, location: q, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                      windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
            NSApp.postEvent(e, atStart: false)
        }
    }

    /// 測試視窗在背景時，macOS 會把第一下點擊當成切換視窗而忽略。讓測試版收得到，不必搶走使用者正在用的視窗
    private static func acceptFirstMouse(in window: NSWindow) {
        let yes: @convention(block) (AnyObject, NSEvent?) -> Bool = { _, _ in true }
        let sel = #selector(NSView.acceptsFirstMouse(for:))
        guard let m = class_getInstanceMethod(NSView.self, sel) else { return }
        var seen = Set<ObjectIdentifier>()
        func visit(_ v: NSView) {
            let c: AnyClass = type(of: v)
            if seen.insert(ObjectIdentifier(c)).inserted {
                class_replaceMethod(c, sel, imp_implementationWithBlock(yes), method_getTypeEncoding(m))
            }
            v.subviews.forEach(visit)
        }
        if let root = window.contentView?.superview ?? window.contentView { visit(root) }
    }

    private static func escape(_ window: NSWindow) { key(window, 53) }

    private static func key(_ window: NSWindow, _ code: UInt16) {
        let c = code == 126 ? "\u{F700}" : code == 36 ? "\r" : "\u{1b}"
        if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                    windowNumber: window.windowNumber, context: nil, characters: c, charactersIgnoringModifiers: c,
                                    isARepeat: false, keyCode: code) { NSApp.postEvent(e, atStart: false) }
    }

    private static func arrange(_ window: NSWindow, _ store: AppStore, log: @escaping (String) -> Void) async {
        func pause(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
        func center(_ i: Int, _ n: Int = 2) -> CGPoint {
            if store.mode == .playback, let t = store.autoFrames[i] { return CGPoint(x: gridFrame.minX + t.midX, y: gridFrame.minY + t.midY) }
            let f = gridFrame, w = f.width / CGFloat(n), h = f.height / CGFloat(n)
            return CGPoint(x: f.minX + (CGFloat(i % n) + 0.5) * w, y: f.minY + (CGFloat(i / n) + 0.5) * h)
        }
        func names(_ s: [CameraRef?]) -> String { s.map { $0.map { store.name(of: $0) } ?? "－" }.joined(separator: "｜") }
        // 對格子按右鍵，從真正的選單點「調整位置」
        func menu(_ i: Int) async {
            var titles: [String] = [], seen: [String] = []
            let token = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { n in
                MainActor.assumeIsolated {
                    guard let m = n.object as? NSMenu, titles.isEmpty else { return }
                    titles = m.items.map { $0.isSeparatorItem ? "—" : $0.title }
                    // 和真人一樣：放開右鍵，用向上鍵從最底下選到「調整位置」按 Return，讓選單自然關閉
                    var tick = 0
                    let t = Timer(timeInterval: 0.08, repeats: true) { t in
                        MainActor.assumeIsolated {
                            tick += 1
                            if tick == 1 { mouse(.rightMouseUp, window, center(i)); return }
                            if tick < 4 { return }
                            seen.append(m.highlightedItem?.title ?? "無")
                            if m.highlightedItem?.title == "調整位置" { key(window, 36); t.invalidate() }
                            else if tick > 22 { key(window, 53); t.invalidate() }
                            else if tick % 2 == 0 { key(window, 126) }
                        }
                    }
                    RunLoop.main.add(t, forMode: .common)
                }
            }
            mouse(.rightMouseDown, window, center(i))
            await pause(2600)
            NotificationCenter.default.removeObserver(token)
            log("  右鍵選單：\(titles.joined(separator: "、")) → 選到 \(seen.joined(separator: ">"))，調整中=\(store.arrangingTiles)")
        }
        func drag(_ a: Int, _ b: Int, shot: String) async {
            let p = center(a), q = center(b)
            if let c = window.contentView, let hit = c.superview?.hitTest(CGPoint(x: p.x, y: c.bounds.height - p.y)) {
                log("    [\(shot)] 收事件：\(String(describing: type(of: hit)).prefix(60)) 接受第一下=\(hit.acceptsFirstMouse(for: nil)) 視窗使用中=\(window.isKeyWindow)")
            }
            mouse(.leftMouseDown, window, p)
            for k in 1...20 {
                let t = CGFloat(k) / 20 * 0.9
                mouse(.leftMouseDragged, window, CGPoint(x: p.x + (q.x - p.x) * t, y: p.y + (q.y - p.y) * t))
                await pause(20)
            }
            await pause(400)
            capture(window, shot)
            mouse(.leftMouseUp, window, CGPoint(x: p.x + (q.x - p.x) * 0.9, y: p.y + (q.y - p.y) * 0.9))
            await pause(120)
            capture(window, shot + "-放開0.1秒")
            await pause(700)
        }
        guard let dev = store.devices.first else { return log("沒有設備") }
        for _ in 0..<40 where dev.webStreaming == nil || dev.channels.isEmpty { await pause(250) }
        let refs = dev.channels.prefix(3).map { CameraRef(deviceID: dev.id, channelID: $0.id) }
        guard refs.count == 3 else { return log("模擬 DVR 沒連上：\(dev.status.text)") }
        store.mode = .live
        store.switchToCustom()
        store.setLayout(4)
        for (i, r) in refs.enumerated() { store.assign(r, to: i) }
        await pause(4000)
        acceptFirstMouse(in: window)
        log("視窗使用中：App=\(NSApp.isActive) 視窗=\(window.isKeyWindow)")
        capture(window, "1-即時")
        log("== 即時：\(names(Array(store.slots.prefix(4))))")
        // 對照：不經選單直接進入調整
        store.arrangingTiles = true; await pause(900)
        await drag(0, 1, shot: "0-不經選單")
        log("  不經選單，第 1 格拖到第 2 格：\(names(Array(store.slots.prefix(4))))")
        store.arrangingTiles = false; await pause(500)
        for (i, r) in refs.enumerated() { store.assign(r, to: i) }
        await pause(500)
        await menu(0)
        capture(window, "2-調整中")
        await drag(0, 1, shot: "3-拖曳中")
        log("  第 1 格拖到第 2 格：\(names(Array(store.slots.prefix(4))))")
        await drag(1, 3, shot: "4-拖到空格")
        log("  第 2 格拖到空的第 4 格：\(names(Array(store.slots.prefix(4))))")
        escape(window); await pause(500)
        log("  Esc → 調整中=\(store.arrangingTiles)")
        await drag(0, 1, shot: "5-沒在調整時拖曳")
        log("  結束後拖曳不應移動：\(names(Array(store.slots.prefix(4))))")
        store.mode = .playback
        store.setPlayback(refs); store.focusPlayback(0)
        await pause(5000)
        log("== 回放：\(names(store.playbackSlots))")
        await menu(0)
        let starts = playbackStarts
        await drag(0, 2, shot: "6-回放拖曳")
        log("  第 1 格拖到第 3 格：\(names(store.playbackSlots))，選取第 \(store.playbackFocus + 1) 格")
        await pause(2500)
        capture(window, "7-回放調整後")
        log("  換位置後重新播放次數：\(playbackStarts - starts)（開始播放共 \(playbackStarts) 次）")
        // 全螢幕：第一次 Esc 只結束調整，第二次才離開
        store.immersive = true; await pause(2500)
        store.arrangingTiles = true; await pause(500)
        capture(window, "8-全螢幕調整")
        escape(window); await pause(500)
        log("  全螢幕第一次 Esc：調整中=\(store.arrangingTiles) 全螢幕=\(store.immersive)")
        escape(window); await pause(2000)
        log("  第二次 Esc：全螢幕=\(store.immersive)")
    }

    /// 自動分割（即時、回放）
    private static func auto(_ window: NSWindow, _ store: AppStore, log: @escaping (String) -> Void) async {
        func pause(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
        func rows(_ f: [Int: CGRect]) -> String {
            Dictionary(grouping: f.values, by: { Int($0.minY) }).sorted { $0.key < $1.key }.map { "\($0.value.count)" }.joined(separator: "＋")
        }
        guard let dev = store.devices.first else { return log("沒有設備") }
        for _ in 0..<40 where dev.webStreaming == nil || dev.channels.isEmpty { await pause(250) }
        let refs = dev.videoChannels.map { CameraRef(deviceID: dev.id, channelID: $0.id) }
        guard refs.count >= 6 else { return log("模擬 DVR 沒連上：\(dev.status.text)") }
        store.mode = .live
        store.switchTo(dev.id)
        store.setLayout(0)
        await pause(4000)
        log("DVR 畫面：選單=\(store.gridChoice) 格子=\(store.visibleSlots.count) 排列=\(rows(store.autoFrames))")
        capture(window, "1-DVR自動")
        store.focusedSlot = 0
        store.moveFocus(dx: 0, dy: 1); log("  第 1 格往下：第 \(store.focusedSlot + 1) 格")
        store.moveFocus(dx: 1, dy: 0); log("  再往右：第 \(store.focusedSlot + 1) 格")
        store.switchToCustom()
        store.setLayout(4)
        for i in 0..<4 { store.clear(slot: i) }
        store.setLayout(0)
        await pause(1200)
        capture(window, "2-自訂空的")
        for (i, r) in refs.prefix(5).enumerated() {
            store.showInLive(r)
            await pause(700)
            log("  加入第 \(i + 1) 支：分割=\(store.layout) 選單=\(store.gridChoice) 排列=\(rows(store.autoFrames)) 選取第 \(store.focusedSlot + 1) 格")
        }
        await pause(2500)
        capture(window, "3-自訂5支")
        store.clear(slot: 1); await pause(900)
        log("  移除第 2 格：排列=\(rows(store.autoFrames))")
        capture(window, "4-自訂移除後")
        // 回放
        store.mode = .playback
        store.setPlayback([refs[0]])
        await pause(4000)
        capture(window, "5-回放1支")
        store.showInPlayback(refs[1]); await pause(5000)
        capture(window, "6-回放2支")
        var starts = playbackStarts
        for r in refs.dropFirst(2) { store.showInPlayback(r); await pause(2500) }
        log("回放：\(store.visiblePlaybackSlots.count) 支，排列=\(rows(store.autoFrames))，加第 3 支起重新載入 \(playbackStarts - starts) 次，選取第 \(store.playbackFocus + 1) 格")
        await pause(2500)
        capture(window, "7-回放滿")
        store.showInPlayback(CameraRef(deviceID: dev.id, channelID: "none")); await pause(400)
        log("  再加一支：\(store.visiblePlaybackSlots.count) 支，提示=\(store.toast ?? "無")")
        starts = playbackStarts
        store.removeFromPlayback(store.playbackFocus); await pause(2500)
        log("  移除選取的：\(store.visiblePlaybackSlots.count) 支，重新載入 \(playbackStarts - starts) 次，選取第 \(store.playbackFocus + 1) 格")
        capture(window, "8-回放移除後")
    }

    /// 手動輸入時間：⌘J 打開月曆，用鍵盤輸入
    private static func jump(_ window: NSWindow, _ store: AppStore, log: @escaping (String) -> Void) async {
        func pause(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
        func key(_ w: NSWindow, _ s: String, _ code: UInt16 = 0, _ flags: NSEvent.ModifierFlags = []) {
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: w.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s,
                                            isARepeat: false, keyCode: code) { NSApp.postEvent(e, atStart: false) }
            }
        }
        guard let dev = store.devices.first else { return log("沒有設備") }
        for _ in 0..<40 where dev.webStreaming == nil || dev.channels.isEmpty { await pause(250) }
        let refs = dev.videoChannels.map { CameraRef(deviceID: dev.id, channelID: $0.id) }
        guard let ref = refs.first else { return log("模擬 DVR 沒連上") }
        store.mode = .playback
        store.setPlayback([ref])
        await pause(4000)
        var starts = playbackStarts
        // ⌘J 打開月曆，用鍵盤輸入時間（空白鍵與句點不可以被當成播放快捷鍵）
        // 句點和空白鍵是播放快捷鍵，在輸入欄裡要當成文字
        acceptFirstMouse(in: window)
        key(window, "d", 2, .command); await pause(1200)
        log("⌘D：下載視窗=\(window.attachedSheet != nil)")
        if let s = window.attachedSheet { key(s, "\u{1b}", 53); await pause(1000); log("  Esc 關閉=\(window.attachedSheet == nil)") }
        key(window, "j", 38, .command); await pause(1200)
        if !NSApp.windows.contains(where: { $0 !== window && $0.isVisible }) {
            log("快捷鍵沒反應，改點日期按鈕")
            let p = CGPoint(x: window.frame.width - 215, y: 81)
            mouse(.leftMouseDown, window, p); mouse(.leftMouseUp, window, p); await pause(1200)
        }
        log("視窗：" + NSApp.windows.filter(\.isVisible).map { "\(type(of: $0))" }.joined(separator: "、") + "，App 使用中=\(NSApp.isActive)，鍵盤視窗=\(NSApp.keyWindow.map { "\(type(of: $0))" } ?? "無")")
        starts = playbackStarts
        guard let pop = NSApp.windows.first(where: { $0 !== window && $0.isVisible && String(describing: type(of: $0)).contains("Popover") }) else { capture(window, "0-沒打開"); return log("月曆沒有打開") }
        capture(pop, "9-月曆")
        let yesterday = dev.timeZone.day(dev.timeZone.today, adding: -1)
        let text = String(dev.timeZone.localString(from: yesterday).prefix(10)).replacingOccurrences(of: "-", with: ".") + " 03:04:05"
        for c in text { key(pop, String(c), c == " " ? 49 : 0); await pause(40) }
        await pause(400)
        capture(pop, "10-輸入時間")
        log("  輸入「\(text)」，欄位=\((pop.firstResponder as? NSTextView)?.string ?? "沒有焦點")，播放重新開始 \(playbackStarts - starts) 次")
        key(pop, "\r", 36); await pause(4500)
        capture(window, "11-跳轉後")
        log("  按 Return：重新開始 \(playbackStarts - starts) 次，月曆關閉=\(!pop.isVisible)")
    }

    /// 回放的「選擇攝影機」視窗：從即時影像進回放只播一支、點選、完成、調換順序、放大
    private static func pick(_ window: NSWindow, _ store: AppStore, log: @escaping (String) -> Void) async {
        func pause(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
        func names() -> String { store.visiblePlaybackSlots.map { store.name(of: store.playbackSlots[$0]!) }.joined(separator: "｜") }
        log("啟動時帶入的回放攝影機：\(store.visiblePlaybackSlots.count) 支，選取第 \(store.playbackFocus + 1) 格，舊設定還在=\(UserDefaults.standard.object(forKey: "playbackLayout") != nil)")
        guard let dev = store.devices.first else { return log("沒有設備") }
        for _ in 0..<40 where dev.webStreaming == nil || dev.channels.isEmpty { await pause(250) }
        let refs = dev.videoChannels.map { CameraRef(deviceID: dev.id, channelID: $0.id) }
        guard refs.count >= 7 else { return log("模擬 DVR 沒連上，或少於 7 支：\(dev.status.text)") }
        log("  " + names())
        // 點視窗裡的第 i 列（清單從分組標題下方開始）
        func click(_ w: NSWindow, _ p: CGPoint) async { mouse(.leftMouseDown, w, p); mouse(.leftMouseUp, w, p); await pause(250) }
        func table(_ v: NSView?) -> NSTableView? { (v as? NSTableView) ?? v?.subviews.lazy.compactMap { table($0) }.first }
        func row(_ sheet: NSWindow, _ i: Int) async {
            guard let t = table(sheet.contentView), t.numberOfRows > i + 1 else { return log("  找不到第 \(i + 1) 列") }
            t.scrollRowToVisible(i + 1); await pause(150)
            let r = t.convert(t.rect(ofRow: i + 1), to: nil)
            await click(sheet, CGPoint(x: r.minX + 60, y: sheet.contentView!.bounds.height - r.midY))
        }
        // 從即時影像進回放：多分割播第 1 格，放大中播放大的那支，右鍵選單播指定的那支
        store.mode = .live; store.switchTo(dev.id); store.setLayout(4); store.focusedSlot = 2; await pause(800)
        store.mode = .playback; await pause(300); log("4 分割、選取第 3 格 → 回放：\(names())")
        store.mode = .live; store.setLayout(0); await pause(300); store.mode = .playback; await pause(300); log("自動分割 → 回放：\(names())")
        store.mode = .live; store.enlargedSlot = 3; await pause(300); store.mode = .playback; await pause(300); log("放大第 4 格 → 回放：\(names())")
        store.mode = .live; store.enlargedSlot = nil; await pause(300); store.openPlayback(refs[4]); await pause(300); log("右鍵回放第 5 支 → 回放：\(names())")
        store.mode = .live; await pause(300); store.mode = .playback; await pause(3500)
        log("視窗沒有自己跳出來=\(window.attachedSheet == nil)")
        acceptFirstMouse(in: window)
        if let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: ProcessInfo.processInfo.systemUptime,
                                    windowNumber: window.windowNumber, context: nil, characters: "5", charactersIgnoringModifiers: "5",
                                    isARepeat: false, keyCode: 23) { NSApp.postEvent(e, atStart: false) }
        await pause(1200)
        log("⌘5 打開視窗=\(window.attachedSheet != nil)")
        if window.attachedSheet == nil { store.choosingPlayback = true; await pause(1200) }
        guard let first = window.attachedSheet else { return log("視窗沒有打開") }
        acceptFirstMouse(in: first)
        capture(first, "1-打開")
        for i in 1..<7 { await row(first, i) }   // 第 7 支超過上限
        capture(first, "2-選滿")
        key(first, 36); await pause(6000)
        log("選滿後按 Return → \(store.visiblePlaybackSlots.count) 支，視窗關閉=\(window.attachedSheet == nil)：\(names())")
        capture(window, "3-六支")
        var starts = PlaybackController.starts
        store.choosingPlayback = true; await pause(1200)
        guard let again = window.attachedSheet else { return log("視窗沒有打開") }
        acceptFirstMouse(in: again)
        await row(again, 0); await row(again, 3); await row(again, 0)   // 取消第 1、4 支，再把第 1 支加到最後
        capture(again, "4-改順序")
        key(again, 36); await pause(2500)
        log("取消第 4 支、第 1 支移到最後：\(names())；開新串流 \(PlaybackController.starts - starts) 次，選取 \(store.playbackRef.map { store.name(of: $0) } ?? "無")（第 \(store.playbackFocus + 1) 格）")
        capture(window, "5-改順序後")
        starts = PlaybackController.starts
        store.choosingPlayback = true; await pause(1000)
        if let s = window.attachedSheet { acceptFirstMouse(in: s); await row(s, 1); escape(s); await pause(1000) }
        log("按 Esc 取消：\(store.visiblePlaybackSlots.count) 支，視窗關閉=\(window.attachedSheet == nil)")
        // 雙擊放大、再雙擊還原
        acceptFirstMouse(in: window)
        func doubleClick(_ p: CGPoint) async {
            for n in 1...2 {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let e = NSEvent.mouseEvent(with: type, location: CGPoint(x: p.x, y: (window.contentView?.bounds.height ?? 0) - p.y), modifierFlags: [],
                                                  timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                                  eventNumber: 0, clickCount: n, pressure: 1) { NSApp.postEvent(e, atStart: false) }
                }
                await pause(60)
            }
            await pause(1200)
        }
        if let f = store.autoFrames[store.visiblePlaybackSlots[1]] {
            await doubleClick(CGPoint(x: gridFrame.minX + f.midX, y: gridFrame.minY + f.midY))
            log("雙擊第 2 格：放大=\(store.playbackZoomed)，選取第 \(store.playbackFocus + 1) 格")
            capture(window, "6-放大")
            await doubleClick(CGPoint(x: gridFrame.midX, y: gridFrame.midY))
            log("再雙擊：放大=\(store.playbackZoomed)，開新串流 \(PlaybackController.starts - starts) 次")
        }
        starts = PlaybackController.starts
        store.openSingle(refs[6]); await pause(3000)
        log("雙擊側邊欄的第 7 支：\(store.visiblePlaybackSlots.count) 支，放大=\(store.playbackZoomed)，開新串流 \(PlaybackController.starts - starts) 次，選取 \(store.playbackRef.map { store.name(of: $0) } ?? "無")")
        for i in store.playbackSlots.indices { store.removeFromPlayback(i) }
        await pause(800)
        capture(window, "7-空的")
        log("全部移除：\(store.visiblePlaybackSlots.count) 支，選取=\(store.playbackRef == nil ? "無" : "還有")")
    }

    /// 滾輪縮放：即時、回放、獨立視窗。送真正的捲動事件，讓 AppKit 自己找接收的畫面
    private static func zoomScene(_ window: NSWindow, _ store: AppStore, log: @escaping (String) -> Void) async {
        func pause(_ ms: Int) async { try? await Task.sleep(for: .milliseconds(ms)) }
        func text(_ z: VideoZoom) -> String { String(format: "%.2f 倍，平移 (%.3f, %.3f)", z.scale, z.pan.width, z.pan.height) }
        /// 滾 n 次。up：手指或滾輪的實際方向；natural：系統開了「自然捲動」
        func wheel(_ w: NSWindow, _ p: CGPoint, up: Bool, _ n: Int, precise: Bool = false, natural: Bool = true, momentum: Bool = false) async {
            guard let c = w.contentView, let main = NSScreen.screens.first else { return }
            let q = w.convertPoint(toScreen: CGPoint(x: p.x, y: c.bounds.height - p.y))
            for i in 0..<n {
                let d: Int32 = (up != natural ? 1 : -1) * (precise ? 6 : 1)
                guard let e = CGEvent(scrollWheelEvent2Source: nil, units: precise ? .pixel : .line, wheelCount: 1, wheel1: d, wheel2: 0, wheel3: 0) else { continue }
                e.location = CGPoint(x: q.x, y: main.frame.height - q.y)
                e.setIntegerValueField(CGEventField(rawValue: 137)!, value: natural ? 1 : 0)
                for f: UInt32 in [51, 91, 92] { e.setIntegerValueField(CGEventField(rawValue: f)!, value: Int64(w.windowNumber)) }
                // 視窗內的位置只能用系統私有函式指定（只在測試版使用）
                typealias SetLocation = @convention(c) (CGEvent, CGPoint) -> Void
                if let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGEventSetWindowLocation") {
                    unsafeBitCast(f, to: SetLocation.self)(e, CGPoint(x: p.x, y: p.y + w.frame.height - c.bounds.height))
                }
                if momentum { e.setIntegerValueField(.scrollWheelEventMomentumPhase, value: 2) }
                guard let n = NSEvent(cgEvent: e) else { continue }
                if i == 0 { log("    事件：視窗=\(n.windowNumber == w.windowNumber) 位置=\(Int(n.locationInWindow.x)),\(Int(n.locationInWindow.y)) 往上=\(n.scrollUp) 精準=\(n.hasPreciseScrollingDeltas) 反轉=\(n.isDirectionInvertedFromDevice) 慣性=\(!n.momentumPhase.isEmpty)") }
                NSApp.postEvent(n, atStart: false)
                await pause(30)
            }
            await pause(350)
        }
        func click(_ p: CGPoint, count: Int = 1) async {
            for n in 1...count {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let e = NSEvent.mouseEvent(with: type, location: CGPoint(x: p.x, y: window.contentView!.bounds.height - p.y), modifierFlags: [],
                                                  timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                                  eventNumber: 0, clickCount: n, pressure: 1) { NSApp.postEvent(e, atStart: false) }
                }
                await pause(60)
            }
            await pause(700)
        }
        /// 影像畫面實際佔的位置（視窗座標，左上角為原點），用來確認真的放大、位置正確
        func surfaces(_ w: NSWindow) -> String {
            guard let c = w.contentView else { return "" }
            func all(_ v: NSView) -> [VideoSurface.LayerHostView] { (v as? VideoSurface.LayerHostView).map { [$0] } ?? v.subviews.flatMap(all) }
            return all(c).map { let l = $0.renderer?.layer, f = $0.convert(l?.presentation()?.frame ?? l?.frame ?? .zero, to: nil).integral; return "\(Int(f.minX)),\(Int(w.frame.height - f.maxY)) \(Int(f.width))×\(Int(f.height))" }.joined(separator: "｜")
        }
        func draw(_ w: NSWindow, _ name: String) {
            capture(w, name)
            guard let v = w.contentView?.superview ?? w.contentView, let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds), let dir = outputDir else { return }
            v.cacheDisplay(in: v.bounds, to: rep)
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appending(path: "自繪-\(name).png"))
            log("    [\(name)] 影像：\(surfaces(w))；倍率按鈕：\(badge.integral)")
        }
        func drag(_ p: CGPoint, by d: CGSize) async {
            mouse(.leftMouseDown, window, p)
            for k in 1...10 { mouse(.leftMouseDragged, window, CGPoint(x: p.x + d.width * CGFloat(k) / 10, y: p.y + d.height * CGFloat(k) / 10)); await pause(20) }
            mouse(.leftMouseUp, window, CGPoint(x: p.x + d.width, y: p.y + d.height)); await pause(400)
        }
        /// 右鍵（或 Control＋點按）打開選單，記下項目後按 Esc 關閉
        func menuTitles(_ p: CGPoint, control: Bool) async -> String {
            var titles: [String] = []
            let token = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: nil) { n in
                MainActor.assumeIsolated {
                    guard titles.isEmpty, let m = n.object as? NSMenu else { return }
                    titles = m.items.filter { !$0.isSeparatorItem }.map(\.title)
                    let t = Timer(timeInterval: 0.4, repeats: false) { _ in MainActor.assumeIsolated { m.cancelTracking() } }
                    RunLoop.main.add(t, forMode: .common)
                }
            }
            defer { NotificationCenter.default.removeObserver(token) }
            for type in control ? [NSEvent.EventType.leftMouseDown, .leftMouseUp] : [.rightMouseDown, .rightMouseUp] {
                if let e = NSEvent.mouseEvent(with: type, location: CGPoint(x: p.x, y: window.contentView!.bounds.height - p.y), modifierFlags: control ? .control : [],
                                              timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                              eventNumber: 0, clickCount: 1, pressure: 1) { NSApp.postEvent(e, atStart: false) }
                await pause(150)
            }
            await pause(900)
            return titles.isEmpty ? "沒有打開" : titles.joined(separator: "、")
        }
        /// 觸控板捏合到 factor 倍（合成手勢事件，只在測試版使用）
        func pinch(_ p: CGPoint, _ factor: Double, step: Int = 30) async {
            guard let c = window.contentView else { return }
            typealias SetLocation = @convention(c) (CGEvent, CGPoint) -> Void
            let steps = 10, each = pow(factor, 1 / Double(steps)) - 1
            for i in 0...(steps + 1) {
                guard let e = CGEvent(source: nil) else { return }
                e.type = CGEventType(rawValue: 29)!
                e.setIntegerValueField(CGEventField(rawValue: 110)!, value: 8)
                e.setIntegerValueField(CGEventField(rawValue: 132)!, value: i == 0 ? 1 : i > steps ? 4 : 2)
                e.setDoubleValueField(CGEventField(rawValue: 113)!, value: i == 0 || i > steps ? 0 : each)
                for f: UInt32 in [51, 91, 92] { e.setIntegerValueField(CGEventField(rawValue: f)!, value: Int64(window.windowNumber)) }
                if let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGEventSetWindowLocation") {
                    unsafeBitCast(f, to: SetLocation.self)(e, CGPoint(x: p.x, y: p.y + window.frame.height - c.bounds.height))
                }
                guard let n = NSEvent(cgEvent: e) else { continue }
                if i == 1, step == 30 { log("    捏合事件：類型=\(n.type.rawValue) 位置=\(Int(n.locationInWindow.x)),\(Int(n.locationInWindow.y)) 倍率=\(n.type == .magnify ? n.magnification : 0)") }
                NSApp.postEvent(n, atStart: false)
                await pause(step)
            }
            await pause(step == 30 ? 400 : 200)
        }
        /// 畫面第 i 格（n×n）裡的位置（0…1）
        func at(_ i: Int, _ x: CGFloat, _ y: CGFloat, _ n: Int = 2) -> CGPoint {
            if store.mode == .playback, !store.playbackZoomed, let t = store.autoFrames[i] { return CGPoint(x: gridFrame.minX + t.minX + t.width * x, y: gridFrame.minY + t.minY + t.height * y) }
            let f = gridFrame, w = f.width / CGFloat(n), h = f.height / CGFloat(n)
            return CGPoint(x: f.minX + (CGFloat(i % n) + x) * w, y: f.minY + (CGFloat(i / n) + y) * h)
        }
        /// 4 分割時 16:9 影像的平移上限（寬、高）
        func limits() -> String {
            let c = VideoZoom.fitted(video: CGSize(width: 16, height: 9), in: CGSize(width: gridFrame.width / 2, height: gridFrame.height / 2))
            return String(format: "%.3f, %.3f", (zoom.scale * c.width - 1) / 2, (zoom.scale * c.height - 1) / 2)
        }
        guard let dev = store.devices.first else { return log("沒有設備") }
        for _ in 0..<40 where dev.webStreaming == nil || dev.channels.isEmpty { await pause(250) }
        let refs = dev.videoChannels.map { CameraRef(deviceID: dev.id, channelID: $0.id) }
        guard refs.count >= 5 else { return log("模擬 DVR 沒連上：\(dev.status.text)") }
        store.mode = .live; store.switchTo(dev.id); store.setLayout(4)
        await pause(4500)
        acceptFirstMouse(in: window)
        log("視窗使用中：App=\(NSApp.isActive) 視窗=\(window.isKeyWindow)")
        draw(window, "1-即時")
        // 反覆放大再還原：影像要真的回到原本大小（曾經偶爾停在還原前的最後一步）
        do {
            let rounds = ProcessInfo.processInfo.environment["DVRVIEWER_UITEST_ROUNDS"].flatMap(Int.init) ?? 8
            let slow = rounds > 8
            if slow { await wheel(window, at(1, 0.25, 0.25), up: true, 5) }
            let home = surfaces(window); var bad: [String] = []
            for i in 0..<rounds {
                if slow { await pinch(at(0, 0.25, 0.3), 2, step: 25); await pinch(at(0, 0.25, 0.3), 0.3, step: 31) }
                else if i % 2 == 0 { await pinch(at(i % 4, 0.25, 0.3), 2, step: 16); await pinch(at(i % 4, 0.25, 0.3), 0.3, step: 16) }
                else { await wheel(window, at(i % 4, 0.3, 0.3), up: true, 12, precise: true); await wheel(window, at(i % 4, 0.7, 0.6), up: false, 16, precise: true) }
                let now = surfaces(window)
                if now != home { bad.append("第 \(i + 1) 次（第 \(i % 4 + 1) 格）\(now)") }
            }
            if slow { log("反覆 \(rounds) 次，沒有回到原位 \(bad.count) 次\(bad.map { "\n    " + $0 }.joined())"); return }
            log("== 反覆放大還原 \(rounds) 次：沒有回到原位 \(bad.count) 次（預期 0）\(bad.map { "\n    " + $0 }.joined())")
        }
        log("== 即時 4 分割")
        await wheel(window, at(1, 0.25, 0.25), up: true, 5); log("  第 2 格左上，一般滾輪往上 5 格：\(text(zoom))（預期 2.49 倍，平移 0.372）")
        draw(window, "2-即時放大")
        log("  放大時按右鍵：\(await menuTitles(at(1, 0.5, 0.5), control: false))")
        log("  Control＋點按：\(await menuTitles(at(1, 0.5, 0.5), control: true))")
        log("  沒放大的第 3 格按右鍵：\(await menuTitles(at(2, 0.5, 0.5), control: false))")
        await pinch(at(0, 0.25, 0.3), 2); log("  第 1 格左上捏合到 2 倍：\(text(zoom))（預期 1.72 倍，平移 0.179, 0.144）"); draw(window, "2b-捏合")
        await pinch(at(0, 0.25, 0.3), 0.3); log("  再捏合縮小：\(text(zoom))（預期還原）")
        await wheel(window, at(1, 0.25, 0.25), up: true, 5, natural: false); log("  關閉自然捲動，往上 5 格：\(text(zoom))（預期 6.19 倍）")
        for (i, x) in [(0, CGFloat(0.95)), (2, 0.9), (3, 0.5)] { await click(at(i, x, 0.05)); log("  點隔壁第 \(i + 1) 格靠近放大那格的地方 → 選取第 \(store.focusedSlot + 1) 格") }
        await drag(at(1, 0.5, 0.5), by: CGSize(width: -80, height: -40)); log("  按住往左上拖 80,40 點：\(text(zoom))，放大單一格=\(store.enlargedSlot != nil)")
        await drag(at(1, 0.7, 0.7), by: CGSize(width: -2000, height: -2000))
        for _ in 0..<6 { await drag(at(1, 0.9, 0.9), by: CGSize(width: -300, height: -200)) }
        log("  一直拖到右下角：\(text(zoom))（上限 ±\(limits()))")
        await wheel(window, at(1, 0.5, 0.5), up: false, 5); log("  再縮小 5 格：\(text(zoom))（上限 ±\(limits()))")
        draw(window, "3-角落縮小")
        if ProcessInfo.processInfo.environment["DVRVIEWER_UITEST_STOP"] != nil { return }
        await wheel(window, at(1, 0.5, 0.5), up: false, 8); log("  縮到底：\(text(zoom))")
        await wheel(window, at(1, 0.5, 0.5), up: true, 10, precise: true); log("  Magic Mouse／觸控板往上 10 次、每次 6 像素：\(text(zoom))（預期 1.82 倍）")
        var c = zoomChanges
        await wheel(window, at(1, 0.5, 0.5), up: true, 10, precise: true, momentum: true); log("  慣性 10 次：變更 \(zoomChanges - c) 次（預期 0）")
        await click(CGPoint(x: at(1, 0, 0).x + 28, y: at(1, 0, 0).y + 18)); log("  點倍率按鈕：\(text(zoom))")
        await wheel(window, at(0, 0.5, 0.5), up: true, 3); log("  第 1 格往上 3 格：\(text(zoom))")
        store.setLayout(1); await pause(500); store.setLayout(4); await pause(500); store.changePage(by: 1); await pause(1500)
        log("  換頁後：\(text(zoom))（同一格換成別支要還原）"); draw(window, "4-換頁後")
        store.changePage(by: -1); await pause(1000)
        await click(at(2, 0.5, 0.5), count: 2); log("  雙擊第 3 格：放大第 \((store.enlargedSlot ?? -1) + 1) 格"); await pause(1500)
        await wheel(window, at(0, 0.5, 0.5, 1), up: true, 4); log("  放大的那格滾 4 格：\(text(zoom))")
        draw(window, "5-即時單格")
        store.enlargedSlot = nil; await pause(800)
        store.switchToCustom(); store.setLayout(4); for (i, r) in refs.prefix(3).enumerated() { store.assign(r, to: i) }
        await pause(1500)
        store.arrangingTiles = true; await pause(600); c = zoomChanges
        await wheel(window, at(0, 0.5, 0.5), up: true, 5); log("  調整位置時滾 5 格：變更 \(zoomChanges - c) 次（預期 0）")
        store.arrangingTiles = false; await pause(500)
        let before = Set(NSApp.windows.map(\.windowNumber))
        openCamera?(refs[1]); await pause(4000)
        if let w = NSApp.windows.first(where: { !before.contains($0.windowNumber) && $0.isVisible && $0.styleMask.contains(.titled) }), let v = w.contentView {
            await wheel(w, CGPoint(x: v.bounds.midX, y: v.bounds.midY), up: true, 4); log("== 獨立視窗滾 4 格：\(text(zoom))（預期 2.07 倍）")
            draw(w, "6-獨立視窗"); w.close(); await pause(500)
        } else { log("== 獨立視窗沒有打開") }
        store.mode = .playback; store.setPlayback(Array(refs.prefix(3))); store.focusPlayback(0)
        await pause(6000); acceptFirstMouse(in: window)
        let starts = PlaybackController.starts
        log("== 回放 3 支")
        log("  按右鍵：\(await menuTitles(at(1, 0.5, 0.5), control: false))")
        await wheel(window, at(1, 0.75, 0.5), up: true, 4); log("  第 2 格右側滾 4 格：\(text(zoom))（預期 2.07 倍，平移 -0.268）")
        await drag(at(1, 0.5, 0.5), by: CGSize(width: 60, height: 0)); log("  往右拖 60 點：\(text(zoom))")
        draw(window, "7-回放放大")
        await click(at(1, 0.5, 0.5), count: 2); await pause(800); log("  雙擊：單獨看=\(store.playbackZoomed)，\(text(zoom))")
        await wheel(window, at(0, 0.5, 0.5, 1), up: true, 2); log("  單獨看時再滾 2 格：\(text(zoom))"); draw(window, "8-回放單獨看")
        store.immersive = true; await pause(2500)
        if !store.chromeHidden { log("  沒有真的進全螢幕（螢幕鎖定？），直接套用全螢幕版面"); store.chromeHidden = true; await pause(800) }
        mouse(.mouseMoved, window, at(0, 0.4, 0.4, 1)); mouse(.mouseMoved, window, at(0, 0.5, 0.5, 1)); await pause(500)
        draw(window, "9-全螢幕"); store.immersive = false; await pause(2500); store.chromeHidden = false; await pause(500)
        await click(at(0, 0.5, 0.5, 1), count: 2); log("  再雙擊：單獨看=\(store.playbackZoomed)，開新串流 \(PlaybackController.starts - starts) 次")
        let span = zoomChanges
        let tl = CGPoint(x: gridFrame.midX, y: gridFrame.maxY + 45)
        draw(window, "10-時間軸前"); await wheel(window, tl, up: true, 8); draw(window, "11-時間軸往上滾後")
        log("== 時間軸上往上滾 8 格：影像縮放變更 \(zoomChanges - span) 次（預期 0），時間軸見截圖 10、11")
    }

    static func startIfRequested(window: NSWindow, store: AppStore) {
        guard let dir = outputDir, !started else { return }
        started = true
        Task { @MainActor in
            var log = ""
            @MainActor func snap(_ name: String) {
                let theme = window.contentView?.superview ?? window.contentView
                var split = ""
                func walk(_ v: NSView, _ depth: Int) {
                    if let s = v as? NSSplitView {
                        split += s.subviews.map { "[x=\(Int($0.frame.minX)) w=\(Int($0.frame.width)) h=\(Int($0.frame.height)) hidden=\($0.isHidden)]" }.joined(separator: " ")
                        return
                    }
                    if depth < 12 { v.subviews.forEach { walk($0, depth + 1) } }
                }
                if let c = window.contentView { walk(c, 0) }
                let opts = NSApp.currentSystemPresentationOptions
                log += "== \(name)\n"
                log += "  全螢幕=\(window.styleMask.contains(.fullScreen)) 視窗=\(Int(window.frame.width))x\(Int(window.frame.height))"
                log += " 內容區=\(window.contentLayoutRect.integral) 工具列可見=\(window.toolbar?.isVisible ?? false)"
                log += " autoHideToolbar=\(opts.contains(.autoHideToolbar)) chromeHidden=\(store.chromeHidden)\n"
                log += "  分割畫面區(global)=\(gridFrame.integral)\n  分割欄位：\(split)\n"
                if let t = theme, let rep = t.bitmapImageRepForCachingDisplay(in: t.bounds) {
                    t.cacheDisplay(in: t.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appending(path: "\(name).png"))
                }
            }
            NSApp.setActivationPolicy(.regular)
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
            // DVRVIEWER_UITEST_SIZE=寬x高：模擬小螢幕（例如 720p 電視）
            if let sz = ProcessInfo.processInfo.environment["DVRVIEWER_UITEST_SIZE"]?.split(separator: "x").compactMap({ Double($0) }), sz.count == 2 {
                window.setFrame(NSRect(x: 0, y: 0, width: sz[0], height: sz[1]), display: true)
            }
            // DVRVIEWER_UITEST_LAYOUT=9：分割數
            if let n = ProcessInfo.processInfo.environment["DVRVIEWER_UITEST_LAYOUT"].flatMap(Int.init) { store.setLayout(n) }
            if scene == "update" {
                // 等開啟時的更新檢查完成，截取左下角提示
                try? await Task.sleep(for: .seconds(12))
                snap("update")
                try? log.write(to: URL(fileURLWithPath: dir).appending(path: "layout.txt"), atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
                return
            }
            if let run = ["arrange": arrange, "auto": auto, "jump": jump, "pick": pick, "zoom": zoomScene][scene] {
                await run(window, store) { log += $0 + "\n" }
                try? log.write(to: URL(fileURLWithPath: dir).appending(path: "layout.txt"), atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
                return
            }
            if scene == "ptz" {
                // 放大第一格並打開雲台面板（等設備連線、查完雲台頻道）
                store.mode = .live
                store.enlargedSlot = 0
                try? await Task.sleep(for: .seconds(10))
                snap("ptz")
                try? log.write(to: URL(fileURLWithPath: dir).appending(path: "layout.txt"), atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
                return
            }
            if scene == "discover" || scene == "sheet" {
                // discover：新增 DVR 視窗自動按「搜尋區網」；sheet：開啟時自動出現的提醒。截取工作表視窗
                try? await Task.sleep(for: .seconds(7))
                if let sheet = window.attachedSheet, let v = sheet.contentView?.superview ?? sheet.contentView,
                   let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                    v.cacheDisplay(in: v.bounds, to: rep)
                    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: dir).appending(path: "discover.png"))
                    log += "== discover 工作表 \(Int(sheet.frame.width))x\(Int(sheet.frame.height))\n"
                } else { log += "== \(scene ?? "")：找不到工作表；視窗：" + NSApp.windows.filter(\.isVisible).map { "\(type(of: $0)) \(Int($0.frame.width))x\(Int($0.frame.height))" }.joined(separator: "、") + "；提醒旗標=\(store.folderSyncRemoved)\n" }
                try? log.write(to: URL(fileURLWithPath: dir).appending(path: "layout.txt"), atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
                return
            }
            if scene == "transcript" {
                store.mode = .playback
                try? await Task.sleep(for: .seconds(5))
                snap("transcript")
                try? log.write(to: URL(fileURLWithPath: dir).appending(path: "layout.txt"), atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
                return
            }
            try? await Task.sleep(for: .seconds(3))
            // DVRVIEWER_UITEST_SIDEBAR=hidden：先收起側邊欄；數字：先拉成這個寬度
            if let sb = ProcessInfo.processInfo.environment["DVRVIEWER_UITEST_SIDEBAR"] {
                // 直接找分割視窗：測試時 App 不一定有焦點，選單動作會找不到對象
                if let split = window.contentView?.firstSplitView {
                    // 收起狀態會跟著系統的視窗記錄保留到下次開啟，先看目前狀態再切換
                    if sb != "keep", (sb == "hidden") != split.isSidebarCollapsed {
                        (split.delegate as? NSSplitViewController)?.toggleSidebar(nil)
                    }
                    if let w = Double(sb) {
                        try? await Task.sleep(for: .seconds(1))
                        split.setPosition(w, ofDividerAt: 0)
                    }
                }
            }
            try? await Task.sleep(for: .seconds(2))
            snap("0-一般")
            log += "  啟用狀態 isActive=\(NSApp.isActive) isKey=\(window.isKeyWindow) 可全螢幕=\(window.collectionBehavior.contains(.fullScreenPrimary)) 行為=\(window.collectionBehavior.rawValue)\n"
            // 按真正的工具列按鈕（不是直接改狀態），並記錄按鈕名稱
            // DVRVIEWER_UITEST_PRESS=state：直接切換狀態（同選單與 Esc）
            let byState = ProcessInfo.processInfo.environment["DVRVIEWER_UITEST_PRESS"] == "state"
            @MainActor func watch(_ seconds: Double) async {
                var last = ""
                let t0 = Date()
                while Date().timeIntervalSince(t0) < seconds {
                    let f = window.frame
                    let now = "\(Int(f.width))x\(Int(f.height)) 全螢幕=\(window.styleMask.contains(.fullScreen))"
                    if now != last { log += String(format: "    %.1f 秒：", Date().timeIntervalSince(t0)) + now + "\n"; last = now }
                    try? await Task.sleep(for: .milliseconds(50))
                }
            }
            @MainActor func press() {
                if byState { log += "  切換狀態\n"; store.toggleImmersive(); return }
                guard let b = fullScreenItem(window) else {
                    log += "  找不到全螢幕按鈕：" + (window.toolbar?.items.map { "\($0.itemIdentifier.rawValue.suffix(12))=\($0.label)" }.joined(separator: "、") ?? "無工具列") + "\n"
                    return
                }
                log += "  按下「\(b.label)」→ \(click(b))\n"
            }
            for round in 1...2 {
                press()
                try? await Task.sleep(for: .milliseconds(300))
                log += "  按下後 0.3 秒：全螢幕=\(window.styleMask.contains(.fullScreen)) isActive=\(NSApp.isActive)\n"
                // 第二輪：動畫途中再按一次，應該被忽略
                if round == 2, ProcessInfo.processInfo.environment["DVRVIEWER_UITEST_DOUBLE"] != "0" { press() }
                await watch(4)
                snap("\(round)a-全螢幕")
                press()
                await watch(4)
                snap("\(round)b-離開後")
            }
            log += "  最後按鈕：\(fullScreenItem(window)?.label ?? "無")\n"
            try? log.write(to: URL(fileURLWithPath: dir).appending(path: "layout.txt"), atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        }
    }
}
#endif
