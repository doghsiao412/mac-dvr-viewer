import SwiftUI

enum TVRoute: Hashable {
    case walls
    case devices
    case wall(WallSource)
    case newDevice
    case editDevice(UUID)
    case settings
}

/// 主畫面：DVR（選監控牆）、管理 DVR、設定。平常開啟 App 會直接進入上次的監控牆，按返回鍵才會看到這裡。
struct HomeView: View {
    @Environment(TVStore.self) private var store
    @AppStorage(TVSettings.openWall) private var openWall = true
    @AppStorage(TVSettings.autoReturn) private var autoReturn = TVSettings.defaultAutoReturn
    @State private var path: [TVRoute] = []
    @State private var launched = false
    @FocusState private var focus: TVRoute?

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if store.devices.isEmpty { welcome } else { home }
            }
            .navigationDestination(for: TVRoute.self) { r in
                switch r {
                case .walls: wallList
                case .devices: deviceList
                case .wall(let s): MonitorView(source: s)
                case .newDevice: DeviceEditorView(id: nil)
                case .editDevice(let id): DeviceEditorView(id: id)
                case .settings: TVSettingsView()
                }
            }
        }
        .onAppear {
            guard !launched else { return }
            launched = true
            if openWall, let last = store.lastWall { path = [.wall(last)] }
        }
        // 停在主畫面或清單很久沒有操作：回到監控牆
        .task(id: IdleKey(path: path, focus: focus)) {
            guard isMenu, autoReturn > 0, store.lastWall != nil else { return }
            try? await Task.sleep(for: .seconds(autoReturn * 60))
            if !Task.isCancelled, let last = store.lastWall { path = [.wall(last)] }
        }
    }

    private struct IdleKey: Hashable { let path: [TVRoute]; let focus: TVRoute? }

    /// 主畫面與兩個清單；編輯 DVR 與設定可能正在輸入，不自動離開
    private var isMenu: Bool { path.isEmpty || path == [.walls] || path == [.devices] }

    // MARK: - 主畫面

    private var home: some View {
        VStack(spacing: 70) {
            Text("DVR Viewer").font(.title2.weight(.semibold))
            HStack(spacing: 50) {
                card(wallEntry, "DVR", "video.fill", detail: "\(store.devices.count) 台 DVR，\(store.cameras(.all).count) 支攝影機")
                card(.devices, "管理 DVR", "externaldrive.connected.to.line.below", detail: deviceSummary.text, warns: deviceSummary.warns)
                card(.settings, "設定", "gearshape", detail: "監控牆、長時間顯示、iCloud")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func card(_ route: TVRoute, _ title: String, _ symbol: String, detail: String, warns: Bool = false) -> some View {
        NavigationLink(value: route) {
            VStack(spacing: 24) {
                Image(systemName: symbol).font(.system(size: 80)).frame(height: 110)
                Text(title).font(.title3.weight(.semibold))
                HStack(spacing: 10) {
                    if warns { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow) }
                    Text(detail).lineLimit(1).opacity(0.7)
                }
                .font(.callout)
            }
            .padding(.horizontal, 24)
            .frame(width: 480, height: 360)
        }
        .buttonStyle(.card)
        .focused($focus, equals: route)
    }

    /// 可以選的監控牆
    private var walls: [WallSource] {
        (store.devices.count > 1 ? [.all] : []) + store.usableCustomViews.map { .custom($0.id) } + store.devices.map { .device($0.id) }
    }

    /// 只有一面監控牆時不用再選一次
    private var wallEntry: TVRoute { walls.count == 1 ? .wall(walls[0]) : .walls }

    private var deviceSummary: (text: String, warns: Bool) {
        let locked = store.devices.filter(\.needsPassword).count
        if locked > 0 { return ("\(locked) 台尚未輸入密碼", true) }
        let failed = store.devices.filter(isError).count
        return failed > 0 ? ("\(failed) 台無法連線", true) : ("加入、編輯或移除", false)
    }

    // MARK: - 清單

    private var wallList: some View {
        List(walls, id: \.self) { w in
            if case .device(let id) = w, let d = store.device(id) {
                row(.wall(w), d.config.name, "video.fill",
                    detail: d.status == .online ? "\(d.videoChannels.count) 支攝影機" : problem(d) ?? d.status.text, warns: isError(d))
            } else {
                row(.wall(w), store.title(w), w == .all ? "square.grid.3x3.fill" : "square.grid.2x2.fill",
                    detail: "\(store.cameras(w).count) 支攝影機")
            }
        }
        .navigationTitle("DVR")
    }

    private var deviceList: some View {
        List {
            ForEach(store.devices) { d in
                row(.editDevice(d.id), d.config.name, "externaldrive.connected.to.line.below",
                    detail: problem(d) ?? d.config.host, warns: isError(d))
            }
            row(.newDevice, "加入 DVR", "plus", detail: "")
        }
        .navigationTitle("管理 DVR")
    }

    /// 清單放不下完整的錯誤訊息，只寫原因；完整訊息在編輯頁與監控牆
    private func problem(_ d: DeviceModel) -> String? {
        guard isError(d) else { return nil }
        return d.needsPassword ? "尚未輸入密碼" : d.passwordRejected ? "帳號或密碼錯誤" : "無法連線"
    }

    private func isError(_ d: DeviceModel) -> Bool { if case .error = d.status { true } else { false } }

    private func row(_ route: TVRoute, _ title: String, _ symbol: String, detail: String, warns: Bool = false) -> some View {
        NavigationLink(value: route) {
            HStack(spacing: 24) {
                Image(systemName: symbol).frame(width: 50)
                Text(title)
                Spacer()
                // 選取時底色是白的，黃色看不清楚
                if warns { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(focus == route ? .orange : .yellow) }
                Text(detail).font(.callout).opacity(0.7).lineLimit(1)
            }
        }
        .focused($focus, equals: route)
    }

    private var welcome: some View {
        VStack(spacing: 40) {
            Image(systemName: "video.fill").font(.system(size: 90)).foregroundStyle(.tint)
            Text("把電視變成監控牆").font(.title2.weight(.semibold))
            Text("已經在 iPhone、iPad 或 Mac 的 DVR Viewer 開啟 iCloud 同步的話，可以直接帶入 DVR 清單，再到「管理 DVR」輸入密碼。輸入文字時，可以用 iPhone 當鍵盤。")
                .font(.callout).multilineTextAlignment(.center).frame(maxWidth: 1100)
            HStack(spacing: 40) {
                if store.sync.enabled {
                    Label("正在等待 iCloud 的 DVR 清單…", systemImage: "icloud")
                } else {
                    Button("從 iCloud 帶入") { store.sync.enable() }
                }
                NavigationLink("手動加入 DVR", value: TVRoute.newDevice)
                NavigationLink("設定", value: TVRoute.settings)
            }
            if let n = store.sync.notice { Text(n).font(.callout).foregroundStyle(.yellow) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
