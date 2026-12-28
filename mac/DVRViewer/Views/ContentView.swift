import AppKit
import SwiftUI

struct ContentView: View {
    @Environment(AppStore.self) private var store
    @State private var editor: DeviceEditorTarget?
    @Environment(\.openSettings) private var openSettings
    @State private var renameText = ""
    @State private var window: NSWindow?
    @State private var columns: NavigationSplitViewVisibility = .automatic
    /// 進入隱藏介面前的側邊欄狀態、視窗是否本來就是全螢幕
    @State private var savedColumns: NavigationSplitViewVisibility = .automatic
    @State private var wasFullScreen = false
    @State private var cursorHider = IdleHider()

    var body: some View {
        @Bindable var store = store
        NavigationSplitView(columnVisibility: $columns) {
            SidebarView(editor: $editor)
                .navigationSplitViewColumnWidth(min: 220, ideal: 260, max: 360)
        } detail: {
            Group {
                if store.devices.isEmpty {
                    ContentUnavailableView {
                        Label("尚未加入 DVR", systemImage: "video.badge.plus")
                    } description: {
                        Text("加入 DVR 的位址、Port 與帳號後，即可觀看即時影像與錄影。")
                    } actions: {
                        VStack(spacing: 12) {
                            Button("加入 DVR…") { editor = .new }
                                .buttonStyle(.glassProminent)
                            // 已在其他裝置設定過：到設定頁開啟 iCloud 同步
                            Button("已在其他裝置設定過？點我設定同步") { openSettings() }
                                .buttonStyle(.link)
                        }
                    }
                } else {
                    switch store.mode {
                    case .live: LiveGridView()
                    case .playback: PlaybackView()
                    }
                }
            }
            .alert("資料夾同步已移除", isPresented: $store.folderSyncRemoved) {
                Button("打開設定") { openSettings() }
                Button("以後再說", role: .cancel) {}
            } message: {
                Text("請改用 iCloud 同步，密碼與自訂畫面也會一起同步。這台 Mac 的 DVR 與自訂畫面都還在；雲端硬碟裡的「DVR Viewer 設定.json」不再使用，可以自行刪除。")
            }
            .overlay(alignment: .bottom) {
                if let t = store.toast {
                    Text(t)
                        .font(.callout)
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .glassEffect(.regular, in: .capsule)
                        // 回放時放在底部控制面板上方，不要蓋住按鈕與時間軸
                        .padding(.bottom, store.mode == .playback ? 172 : 16)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.snappy, value: store.toast)
        }
        // 關閉視窗後 App 仍在背景執行：重新打開主視窗時從靜音開始，並依設定決定是否回到上次的畫面
        .onAppear { store.mainWindowOpened() }
        .task { store.retireFolderSync() }
        .background(WindowReader { w in
            guard window !== w else { return }
            window = w
            #if DEBUG
            if let w { UITestHarness.startIfRequested(window: w, store: store) }
            #endif
        })
        .onChange(of: store.immersive) { _, on in applyImmersive(on) }
        .onChange(of: store.addDeviceRequested) { _, _ in editor = .new }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willEnterFullScreenNotification)) { fullScreenWillChange($0) }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification)) { fullScreenWillChange($0) }
        // 全螢幕動畫完成後才收合介面
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { n in
            guard (n.object as? NSWindow) === window else { return }
            store.fullScreenAnimating = false
            if store.immersive { hideChrome() }
        }
        // 從綠色按鈕或 ⌃⌘F 離開系統全螢幕：一併恢復介面
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didExitFullScreenNotification)) { n in
            guard (n.object as? NSWindow) === window else { return }
            store.fullScreenAnimating = false
            if store.immersive { store.immersive = false } else { showChrome() }
        }
        // 全螢幕時滑鼠靜止 3 秒隱藏游標
        .onContinuousHover { _ in if store.immersive { cursorHider.poke() } }
        .background {
            if store.immersive, !store.arrangingTiles {   // 調整位置時 Esc 先結束調整
                Button("") { store.toggleImmersive() }
                    .keyboardShortcut(.escape, modifiers: [])
                    .opacity(0).accessibilityHidden(true)
            }
        }
        .toolbar {
            if !store.devices.isEmpty {
                ToolbarItem(placement: .navigation) { DeviceSwitcher() }
            }
            if !store.exports.jobs.isEmpty {
                ToolbarItem(placement: .primaryAction) { ExportToolbarButton() }
            }
            ToolbarItem(placement: .principal) {
                Picker("模式", selection: $store.mode) {
                    ForEach(ViewMode.allCases) { m in
                        Label(m.title, systemImage: m.symbol).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .labelStyle(.titleAndIcon)
            }
            if store.mode == .playback {
                ToolbarItem(placement: .primaryAction) {
                    Picker("回放分割", selection: Binding(get: { store.playbackLayout }, set: { store.setPlaybackLayout($0) })) {
                        Label("自動", systemImage: "rectangle.3.group").tag(0)
                        Label("1", systemImage: "square").tag(1)
                        Label("4", systemImage: "square.grid.2x2").tag(4)
                    }
                    .pickerStyle(.segmented)
                    .help("同步回放分割畫面，所有畫面播放同一時間。自動：點左側頻道就加進來，依數量排列，最多 \(AppStore.maxAutoPlayback) 支（⌘5）")
                }
            }
            if !store.devices.isEmpty {
                ToolbarItem(placement: .primaryAction) {
                    Button { store.toggleImmersive() } label: {
                        Label(store.immersive ? "離開全螢幕" : "全螢幕",
                              systemImage: store.immersive ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    }
                    .help(store.immersive ? "離開全螢幕（⇧⌘F 或 Esc）" : "全螢幕並隱藏介面（⇧⌘F，按 Esc 離開）")
                }
            }
            if store.mode == .live {
                ToolbarItem(placement: .primaryAction) {
                    Picker("分割", selection: Binding(get: { store.gridChoice }, set: { store.setLayout($0) })) {
                        Label("自動", systemImage: "rectangle.3.group").tag(0)
                        Label("1", systemImage: "square").tag(1)
                        Label("4", systemImage: "square.grid.2x2").tag(4)
                        Label("9", systemImage: "square.grid.3x3").tag(9)
                        Label("16", systemImage: "square.grid.4x3.fill").tag(16)
                    }
                    .pickerStyle(.segmented)
                    .help("分割畫面（⌘1–⌘4）。自動：依攝影機數量與視窗大小排列，不留空格（⌘5）")
                }
            }
        }
        .onChange(of: store.downloadFlight) { _, _ in
            // 等下載視窗的關閉動畫結束再飛，兩個動畫不要搶同一段時間
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(300))
                guard let win = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true && $0.isVisible })
                        ?? NSApp.mainWindow else { return }
                DownloadFlight.run(in: win) { store.downloadLanded += 1 }
            }
        }
        .alert("重新命名頻道", isPresented: Binding(get: { store.renaming != nil }, set: { if !$0 { store.renaming = nil } })) {
            TextField("名稱", text: $renameText)
            Button("儲存") { if let r = store.renaming { store.rename(r, to: renameText) }; store.renaming = nil }
            Button("恢復預設名稱") { if let r = store.renaming { store.rename(r, to: "") }; store.renaming = nil }
            Button("取消", role: .cancel) { store.renaming = nil }
        } message: {
            Text("名稱只存在本 App，不會修改 DVR 的設定。")
        }
        .onChange(of: store.renaming) { _, r in
            if let r { renameText = store.name(of: r) }
        }
        .sheet(isPresented: $store.editingDeviceOrder) { DeviceOrderSheet() }
        .modifier(CustomViewDialogs())
        .alert("部分畫面無法顯示",
               isPresented: Binding(get: { store.liveLimitDevice != nil }, set: { if !$0 { store.liveLimitDevice = nil } }),
               presenting: store.liveLimitDevice.flatMap { store.device($0) }) { dev in
            Button("開啟設備設定") { editor = .edit(dev.config); store.liveLimitDevice = nil }
            Button("稍後", role: .cancel) { store.liveLimitDevice = nil }
        } message: { dev in
            Text("「\(dev.config.name)」同時只能透過網頁連線顯示約 6 個畫面。要同時看更多畫面，請在設備設定填入正確的「影像服務 Port」（DVR 預設 6036；若路由器有轉發成其他 Port，請填外部 Port）。")
        }
        #if DEBUG
        .onAppear { if UITestHarness.scene == "discover" { editor = .new } }
        #endif
        .sheet(item: $editor) { target in
            DeviceEditorView(target: target)
        }
    }
}

extension ContentView {
    /// 進入／離開隱藏介面。
    /// 不自己移除工具列（SwiftUI 在全螢幕中移除再加回工具列會讓側邊欄與內容版面錯亂，
    /// 隱藏的工具列區域也會擋住滑鼠）。工具列由 `windowToolbarFullScreenVisibility(.onHover)`
    /// 在全螢幕時自動隱藏：影像延伸到螢幕頂端，滑鼠移到最上方時工具列滑出。
    func applyImmersive(_ on: Bool) {
        if on {
            // 上次就收起側邊欄時，重開 App 後 `columns` 仍是 .automatic，要看實際狀態
            if let split = window?.contentView?.firstSplitView, split.isSidebarCollapsed {
                savedColumns = .detailOnly
            } else {
                savedColumns = columns == .detailOnly ? .automatic : columns
            }
            wasFullScreen = window?.styleMask.contains(.fullScreen) ?? false
            if let w = window, !wasFullScreen {
                toggleFullScreen(w)   // 介面在 didEnterFullScreen 時收合
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(2))
                    if store.immersive && !store.chromeHidden && (window?.styleMask.contains(.fullScreen) ?? false) { hideChrome() }
                }
            } else {
                hideChrome()
            }
            store.showToast("按 Esc 離開全螢幕")
        } else {
            cursorHider.stop()
            showChrome()
            if let w = window, !wasFullScreen, w.styleMask.contains(.fullScreen) { toggleFullScreen(w) }
        }
    }

    /// 延後一拍再切換：在工具列按鈕的點擊處理途中直接切換，離開時視窗會縮成最小尺寸，不會回到原本大小
    private func toggleFullScreen(_ w: NSWindow) {
        markFullScreenAnimating()   // 從這一刻起就不接受再次切換
        DispatchQueue.main.async { w.toggleFullScreen(nil) }
    }

    func fullScreenWillChange(_ n: Notification) {
        if (n.object as? NSWindow) === window { markFullScreenAnimating() }
    }

    private func markFullScreenAnimating() {
        store.fullScreenAnimating = true
        // 保險：系統沒能完成切換時不會送出完成通知，不要讓按鈕一直失效
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            store.fullScreenAnimating = false
        }
    }

    func hideChrome() {
        guard !store.chromeHidden else { return }
        columns = .detailOnly
        store.chromeHidden = true
    }

    func showChrome() {
        guard store.chromeHidden else { return }
        store.chromeHidden = false
        // 原本收起側邊欄就維持收起：打開會讓分割畫面變窄，每一格多出黑邊
        columns = savedColumns
    }
}

enum DeviceEditorTarget: Identifiable {
    case new
    case edit(DeviceConfig)

    var id: String {
        switch self {
        case .new: return "new"
        case .edit(let c): return c.id.uuidString
        }
    }
}

/// 工具列：切換即時畫面要看的 DVR，或自訂畫面
struct DeviceSwitcher: View {
    @Environment(AppStore.self) private var store

    var body: some View {
        let current = store.currentDeviceID
        Menu {
            if store.mode == .live {
                Section("自訂畫面") {
                    ForEach(store.customViews) { v in
                        Button {
                            store.switchToCustom(v.id)
                        } label: {
                            if current == nil && v.id == store.customID { Label(v.name, systemImage: "checkmark") } else { Text(v.name) }
                        }
                    }
                }
                Divider()
            }
            Section("DVR") {
            ForEach(store.devices) { dev in
                Button {
                    store.switchTo(dev.id)
                } label: {
                    if dev.id == current { Label(dev.config.name, systemImage: "checkmark") } else { Text(dev.config.name) }
                }
            }
            }
            Divider()
            if store.mode == .live {
                Button("新增自訂畫面…") { store.customNameEdit = .new }
                if current == nil, let c = store.currentCustom {
                    Button("重新命名「\(c.name)」…") { store.customNameEdit = .rename(c.id) }
                    Button("移除「\(c.name)」…") { store.deletingCustom = c.id }
                        .disabled(store.customViews.count <= 1)
                }
            }
            if store.devices.count > 1 {
                Button("編輯 DVR 順序…") { store.editingDeviceOrder = true }
            }
        } label: {
            // 自己畫標籤：箭頭固定在最右側，寬度依名稱自動調整
            let dev = current.flatMap { store.device($0) }
            HStack(spacing: 6) {
                Image(systemName: dev != nil ? "server.rack" : "square.grid.2x2")
                Text(dev?.config.name ?? store.currentCustom?.name ?? "自訂畫面")
                    .lineLimit(1)
                    .fixedSize()
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
            }
        }
        .menuIndicator(.hidden)
        // 依名稱長度顯示完整名稱（工具列預設會把文字截斷）
        .fixedSize()
        .help("DVR 畫面顯示整台 DVR 的所有頻道；自訂畫面可從左側自選頻道（⌥⌘0 自訂、⌥⌘1–⌥⌘9 DVR、⌥⌘←／→ 上一台／下一台）")
    }
}

/// 編輯 DVR 順序：拖曳列調整（側邊欄、切換選單與 ⌥⌘1–9 都依此順序）
struct DeviceOrderSheet: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("編輯 DVR 順序").font(.headline).padding([.horizontal, .top], 16)
            Text("拖曳調整順序，或用右側箭頭移動。").font(.callout).foregroundStyle(.secondary)
                .padding(.horizontal, 16).padding(.top, 4)
            List {
                ForEach(Array(store.devices.enumerated()), id: \.element.id) { i, dev in
                    HStack {
                        Image(systemName: "line.3.horizontal").foregroundStyle(.tertiary)
                        Text(i < 9 ? "⌥⌘\(i + 1)" : "").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            .frame(width: 34, alignment: .leading)
                        Text(dev.config.name)
                        Spacer()
                        Button { withAnimation(.snappy) { store.moveDevice(dev.id, by: -1) } } label: { Image(systemName: "chevron.up") }
                            .disabled(i == 0)
                        Button { withAnimation(.snappy) { store.moveDevice(dev.id, by: 1) } } label: { Image(systemName: "chevron.down") }
                            .disabled(i == store.devices.count - 1)
                    }
                    .buttonStyle(.borderless)
                    .padding(.vertical, 3)
                }
                .onMove { store.moveDevices(fromOffsets: $0, toOffset: $1) }
            }
            .listStyle(.inset)
            .frame(minHeight: 220)
            HStack {
                Spacer()
                Button("完成") { dismiss() }
                    .buttonStyle(.glassProminent)
                    .keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .frame(width: 380, height: 360)
    }
}

/// 自訂畫面的新增／重新命名／移除對話框
struct CustomViewDialogs: ViewModifier {
    @Environment(AppStore.self) private var store
    @State private var customName = ""

    func body(content: Content) -> some View {
        content
            .alert(store.customNameEdit == .new ? "新增自訂畫面" : "重新命名自訂畫面",
                   isPresented: Binding(get: { store.customNameEdit != nil }, set: { if !$0 { store.customNameEdit = nil } })) {
                TextField("名稱", text: $customName)
                Button(store.customNameEdit == .new ? "新增" : "儲存") {
                    switch store.customNameEdit {
                    case .new: store.addCustomView(named: customName)
                    case .rename(let id): store.renameCustomView(id, to: customName)
                    case nil: break
                    }
                    store.customNameEdit = nil
                }
                Button("取消", role: .cancel) { store.customNameEdit = nil }
            } message: {
                if store.customNameEdit == .new { Text("新增後從左側點選或拖曳頻道到格子中。") }
            }
            .onChange(of: store.customNameEdit) { _, e in
                switch e {
                case .new: customName = "自訂畫面 \(store.customViews.count + 1)"
                case .rename(let id): customName = store.customViews.first { $0.id == id }?.name ?? ""
                case nil: break
                }
            }
            .confirmationDialog("移除這個自訂畫面？",
                                isPresented: Binding(get: { store.deletingCustom != nil }, set: { if !$0 { store.deletingCustom = nil } }),
                                presenting: store.deletingCustom.flatMap { id in store.customViews.first { $0.id == id } }) { v in
                Button("移除「\(v.name)」", role: .destructive) { store.deleteCustomView(v.id); store.deletingCustom = nil }
            } message: { _ in
                Text("只會移除這個畫面的排列，不影響 DVR 或錄影。")
            }
    }
}
