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

    /// DVRVIEWER_UITEST_SCENE=transcript：回放頁並開啟逐字稿面板（只截圖，不進全螢幕）；discover：新增 DVR 視窗自動搜尋區網；sheet：開啟時的提醒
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
