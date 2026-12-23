import SwiftUI

enum TVRoute: Hashable {
    case wall(WallSource)
    case newDevice
    case editDevice(UUID)
    case settings
}

/// 選單：選擇監控牆、DVR 設定與 App 設定。平常開啟 App 會直接進入上次的監控牆，按返回鍵才會看到這裡。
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
                if store.devices.isEmpty { welcome } else { menu }
            }
            .navigationDestination(for: TVRoute.self) { r in
                switch r {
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
        // 停在選單很久沒有操作：回到監控牆
        .task(id: IdleKey(path: path, focus: focus)) {
            guard path.isEmpty, autoReturn > 0, store.lastWall != nil else { return }
            try? await Task.sleep(for: .seconds(autoReturn * 60))
            if !Task.isCancelled, let last = store.lastWall { path = [.wall(last)] }
        }
    }

    private struct IdleKey: Hashable { let path: [TVRoute]; let focus: TVRoute? }

    private var menu: some View {
        List {
            Section("監控牆") {
                if store.devices.count > 1 {
                    row(.wall(.all), "全部攝影機", "square.grid.3x3.fill", detail: "\(store.cameras(.all).count) 支攝影機")
                }
                ForEach(store.usableCustomViews) { v in
                    row(.wall(.custom(v.id)), v.name, "square.grid.2x2.fill", detail: "\(store.cameras(.custom(v.id)).count) 支攝影機")
                }
                ForEach(store.devices) { d in
                    row(.wall(.device(d.id)), d.config.name, "video.fill",
                        detail: d.status == .online ? "\(d.videoChannels.count) 支攝影機" : d.status.text, warns: isError(d))
                }
            }
            Section("DVR 設定") {
                ForEach(store.devices) { d in
                    row(.editDevice(d.id), d.config.name, "externaldrive.connected.to.line.below", detail: d.needsPassword ? "尚未輸入密碼" : d.config.host, warns: d.needsPassword)
                }
                row(.newDevice, "加入 DVR", "plus", detail: "")
            }
            Section {
                row(.settings, "設定", "gearshape", detail: "")
            }
        }
        .navigationTitle("DVR Viewer")
    }

    private func isError(_ d: DeviceModel) -> Bool { if case .error = d.status { true } else { false } }

    private func row(_ route: TVRoute, _ title: String, _ symbol: String, detail: String, warns: Bool = false) -> some View {
        NavigationLink(value: route) {
            HStack(spacing: 24) {
                Image(systemName: symbol).frame(width: 50)
                Text(title)
                Spacer()
                if warns { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow) }
                Text(detail).font(.callout).opacity(0.7).lineLimit(1)
            }
        }
        .focused($focus, equals: route)
    }

    private var welcome: some View {
        VStack(spacing: 40) {
            Image(systemName: "video.fill").font(.system(size: 90)).foregroundStyle(.tint)
            Text("把電視變成監控牆").font(.title2.weight(.semibold))
            Text("已經在 iPhone、iPad 或 Mac 的 DVR Viewer 開啟 iCloud 同步的話，可以直接帶入 DVR 清單，再到「DVR 設定」輸入密碼。輸入文字時，可以用 iPhone 當鍵盤。")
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
