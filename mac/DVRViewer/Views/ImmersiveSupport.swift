import AppKit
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
    /// arrange 情境連模擬 DVR 播放影像，其他情境不開串流
    static var streams: Bool { !enabled || scene == "arrange" }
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

    /// DVRVIEWER_UITEST_SCENE=transcript：回放頁並開啟逐字稿面板（只截圖，不進全螢幕）；discover：新增 DVR 視窗自動搜尋區網；sheet：開啟時的提醒；arrange：右鍵「調整位置」後拖曳（要先有模擬 DVR）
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
            let f = gridFrame, w = f.width / CGFloat(n), h = f.height / CGFloat(n)
            return CGPoint(x: f.minX + (CGFloat(i % n) + 0.5) * w, y: f.minY + (CGFloat(i / n) + 0.5) * h)
        }
        func names(_ s: [CameraRef?]) -> String { s.map { $0.map { store.name(of: $0) } ?? "－" }.joined(separator: "｜") }
        // 對格子按右鍵，從真正的選單點「調整位置」
        func menu(_ i: Int) async {
            var titles: [String] = []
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
            log("  右鍵選單：\(titles.joined(separator: "、")) → 調整中=\(store.arrangingTiles)")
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
        store.playbackSlots = refs.map { $0 } + [nil]
        store.playbackFocus = 0; store.playbackRef = refs[0]; store.playbackLayout = 4
        store.mode = .playback
        await pause(5000)
        log("== 回放：\(names(store.playbackSlots))")
        await menu(0)
        let starts = playbackStarts
        await drag(0, 3, shot: "6-回放拖到空格")
        log("  第 1 格拖到空的第 4 格：\(names(store.playbackSlots))，選取第 \(store.playbackFocus + 1) 格")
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
            if scene == "arrange" {
                await arrange(window, store) { log += $0 + "\n" }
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
