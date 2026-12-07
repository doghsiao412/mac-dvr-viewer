import DVRKit
import SwiftUI

extension EnvironmentValues {
    /// 目前是左右分欄版面（左側已列出所有攝影機，單頻道畫面不必再列頻道清單）
    @Entry var phoneSplitLayout = false
}

/// 右側要顯示的內容
enum WideItem: Hashable {
    /// 一台 DVR 的分割畫面
    case grid(UUID)
    /// 單一攝影機
    case camera(CameraRef)
}

/// 寬螢幕版面（iPhone Duo 展開內螢幕）：類似電腦版，左側列出所有 DVR 與攝影機，右側顯示分割畫面或單一攝影機。
/// 不用 NavigationSplitView：它依水平尺寸類別決定是否收合，在 iPhone 上可能被收成單欄。
struct WideRootView: View {
    @Environment(PhoneStore.self) private var store
    @State private var selection: WideItem?
    /// 右側的導覽路徑（分割畫面點進單頻道、單頻道進回放）
    @State private var path: [PhoneRoute] = []
    /// 切換選取後要套用的導覽路徑（選取改變時會清空路徑）
    @State private var pendingPath: [PhoneRoute]?
    @State private var editor: EditorTarget?
    @State private var removing: DeviceModel?
    @AppStorage("phone.wide.sidebar") private var sidebarVisible = true

    private static let sidebarWidth: CGFloat = 300

    var body: some View {
        HStack(spacing: 0) {
            if sidebarVisible {
                NavigationStack { sidebar }
                    .frame(width: Self.sidebarWidth)
                    .transition(.move(edge: .leading))
                Divider().ignoresSafeArea()
            }
            NavigationStack(path: $path) {
                detailRoot
                    .navigationDestination(for: PhoneRoute.self) { route in
                        switch route {
                        case .live(let ref):
                            if let device = device(ref.deviceID) {
                                LiveView(device: device, channelID: ref.channelID)
                            }
                        case .playback(let ref):
                            if let device = device(ref.deviceID) {
                                PlaybackView(device: device, channelID: ref.channelID)
                            }
                        }
                    }
            }
            .environment(\.phoneSplitLayout, true)
        }
        .onAppear { if selection == nil, let d = store.devices.first { selection = .grid(d.id) } }
        .onChange(of: selection) { _, _ in path = pendingPath ?? []; pendingPath = nil }
        .onChange(of: store.devices.map(\.id)) { _, ids in
            // 選取的 DVR 被刪除（或還沒選）：改選第一台
            let current: UUID? = switch selection {
            case .grid(let id): id
            case .camera(let ref): ref.deviceID
            case nil: nil
            }
            if current.map({ !ids.contains($0) }) ?? true { selection = ids.first.map { .grid($0) } }
        }
        .sheet(item: $editor) { target in
            DeviceEditorView(target: target)
        }
        .confirmationDialog("刪除這台 DVR？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            presenting: removing) { dev in
            Button("刪除「\(dev.config.name)」", role: .destructive) { store.delete(dev) }
        } message: { _ in
            Text("只會刪除本 App 中的設定與密碼，不會影響 DVR 或錄影。")
        }
    }

    private func open(_ item: WideItem, path p: [PhoneRoute]) {
        if selection == item { path = p } else { pendingPath = p; selection = item }
    }

    private func device(_ id: UUID) -> DeviceModel? { store.devices.first { $0.id == id } }

    // MARK: - 左側

    private var sidebar: some View {
        List(selection: $selection) {
            ForEach(store.devices) { dev in
                Section {
                    Label("所有畫面", systemImage: "square.grid.2x2")
                        .tag(WideItem.grid(dev.id))
                    if dev.channels.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(dev.status == .online ? "沒有頻道" : dev.status.text)
                                .font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            if case .error = dev.status {
                                Button("重新連線") { dev.reconnect(retryLogin: true) }.font(.caption)
                            }
                        }
                        .selectionDisabled()
                    }
                    ForEach(dev.orderedChannels, id: \.id) { ch in
                        channelRow(dev, ch)
                    }
                } header: {
                    deviceHeader(dev)
                }
            }
        }
        .listStyle(.sidebar)
        .overlay {
            if store.devices.isEmpty {
                ContentUnavailableView {
                    Label("尚未加入 DVR", systemImage: "video.badge.plus")
                } description: {
                    Text("點右上角的「＋」輸入 DVR 的位址與帳號。")
                }
            }
        }
        .navigationTitle("DVR Viewer")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("加入 DVR", systemImage: "plus") { editor = .new }
            }
        }
    }

    private func channelRow(_ dev: DeviceModel, _ ch: DVRChannel) -> some View {
        let ref = CameraRef(deviceID: dev.id, channelID: ch.id)
        let on = dev.isOnline(ch.id)
        return Label {
            Text(dev.displayName(ch.id)).foregroundStyle(on ? .primary : .secondary)
        } icon: {
            Image(systemName: on ? "video.fill" : "video.slash")
                .foregroundStyle(on ? Color.accentColor : .secondary)
        }
        .tag(WideItem.camera(ref))
        .selectionDisabled(!on)
        .accessibilityValue(on ? "" : "離線")
        .contextMenu {
            Button { selection = .camera(ref) } label: { Label("即時影像", systemImage: "video") }
                .disabled(!on)
            Button { open(.camera(ref), path: [.playback(ref)]) } label: {
                Label("錄影回放", systemImage: "clock.arrow.circlepath")
            }
        }
    }

    private func deviceHeader(_ dev: DeviceModel) -> some View {
        HStack(spacing: 6) {
            Circle().fill(statusColor(dev.status)).frame(width: 8, height: 8)
                .accessibilityHidden(true)
            Text(dev.config.name)
            Spacer()
            if dev.status == .online {
                Text("\(dev.online.count)/\(dev.channels.count)")
                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    .accessibilityLabel("\(dev.online.count) 個頻道在線，共 \(dev.channels.count) 個")
            }
            Menu {
                Button { editor = .edit(dev.config) } label: { Label("編輯", systemImage: "pencil") }
                Button { dev.reconnect(retryLogin: true) } label: { Label("重新連線", systemImage: "arrow.clockwise") }
                Divider()
                Button(role: .destructive) { removing = dev } label: { Label("刪除", systemImage: "trash") }
            } label: {
                Image(systemName: "ellipsis.circle").imageScale(.large)
                    .frame(minWidth: 32, minHeight: 32)
            }
            .accessibilityLabel("\(dev.config.name) 選項")
        }
    }

    private func statusColor(_ s: DeviceModel.Status) -> Color {
        switch s {
        case .online: return .green
        case .connecting: return .orange
        case .error: return .red
        case .disconnected: return .gray
        }
    }

    // MARK: - 右側

    @ViewBuilder private var detailRoot: some View {
        Group {
            switch selection {
            case .grid(let id):
                if let dev = device(id) {
                    ChannelGridView(device: dev).id(id)
                }
            case .camera(let ref):
                if let dev = device(ref.deviceID) {
                    // 左右滑切換攝影機時，左側選取跟著移動
                    LiveView(device: dev, channelID: ref.channelID,
                             onChannelChange: { selection = .camera(CameraRef(deviceID: ref.deviceID, channelID: $0)) })
                        .id(ref)
                }
            case nil:
                ContentUnavailableView("選擇左側的 DVR 或攝影機", systemImage: "sidebar.left")
            }
        }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button {
                    withAnimation(.snappy) { sidebarVisible.toggle() }
                } label: {
                    Label(sidebarVisible ? "隱藏側邊欄" : "顯示側邊欄", systemImage: "sidebar.left")
                }
            }
        }
    }
}
