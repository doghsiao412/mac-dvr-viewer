import DVRKit
import SwiftUI

/// 首頁與整體導覽。用 NavigationSplitView：系統依可用寬度自動切換——
/// - 窄（iPhone、iPhone Duo 外螢幕）：收合成單欄，首頁是 DVR 清單，點進去是分割畫面
/// - 寬（iPhone Duo 展開內螢幕）：左側列出所有 DVR 與攝影機，右側顯示分割畫面或單一攝影機
/// 兩種呈現共用同一份選取與路徑，摺疊／展開時停在同一個畫面；即時串流由 `LiveStreamPool` 持有，畫面重建時直接接手。
struct DeviceListView: View {
    /// 回報給外層：目前只顯示影像
    @Binding var videoOnly: Bool

    @Environment(PhoneStore.self) private var store
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.verticalSizeClass) private var vSize
    @State private var nav = PhoneNav()
    @State private var editor: EditorTarget?
    @State private var editMode: EditMode = .inactive
    @State private var removing: DeviceModel?
    @State private var viewEditor: CustomView?
    @State private var removingView: CustomView?
    @State private var showSettings = false
    /// 分欄時收起頻道的 DVR（ID 以逗號分隔；只存在這台裝置）
    @AppStorage("phone.collapsedDevices") private var collapsedIDs = ""
    /// 使用者自己收起／打開左側清單
    @State private var columns: NavigationSplitViewVisibility = .all
    /// 全畫面時展開（iPhone Duo）：系統會自己打開左側清單，重新套用一次「只顯示右側」
    @State private var unfolding = false
    /// 切換選取後要套用的路徑（選取改變時會清空路徑）
    @State private var pendingPath: [PhoneRoute]?
    /// 「初始畫面」只在開啟 App 時套用一次
    @State private var appliedStart = false

    private var split: Bool { hSize == .regular }

    /// 全畫面，或一般 iPhone 橫放看單一畫面時，只顯示右側
    private var columnVisibility: Binding<NavigationSplitViewVisibility> {
        Binding {
            onlyVideo && !unfolding ? .detailOnly : columns
        } set: { v in
            // 全畫面、橫放強制只顯示右側時，系統寫回的 .detailOnly 不要記下來（否則結束全畫面後左側不會回來）
            if !onlyVideo { columns = v }
        }
    }

    /// 全畫面，或手機橫放看單一攝影機：只留影像，收起左側清單與分頁標籤
    private var onlyVideo: Bool {
        let watching = !nav.path.isEmpty || { if case .camera = nav.selection { true } else { false } }()
        return nav.fullScreen || (vSize == .compact && watching)
    }

    var body: some View {
        let _ = nav.note(sizeClass: hSize)
        NavigationSplitView(columnVisibility: columnVisibility) {
            sidebar
        } detail: {
            NavigationStack(path: $nav.path) {
                detailRoot
                    .navigationDestination(for: PhoneRoute.self) { PhoneDestination(route: $0) }
            }
        }
        .navigationSplitViewStyle(.balanced)
        .toolbarVisibility(onlyVideo ? .hidden : .automatic, for: .tabBar)
        .onChange(of: onlyVideo, initial: true) { _, on in videoOnly = on }
        .environment(\.phoneNav, nav)
        .onChange(of: nav.fullScreen) { _, on in if !on { PhoneOrientation.unlock() } }
        .onChange(of: nav.selection) { _, _ in
            nav.path = []
            guard let path = pendingPath else { return }
            pendingPath = nil
            // 系統會在選取改變的同一輪把堆疊清空，同時設定的路徑會被蓋掉（摺疊時跳回分割畫面）：晚一輪再推入
            Task { @MainActor in
                var t = Transaction()
                t.disablesAnimations = true
                withTransaction(t) { nav.path = path }
                nav.keepFullScreen = false
            }
        }
        .onChange(of: split, initial: true) { _, s in
            openStartDevice()
            if s, onlyVideo {
                unfolding = true
                Task { try? await Task.sleep(for: .milliseconds(100)); unfolding = false }
            }
            // 展開成分欄時右側不要空白：沒選東西就選第一台
            if s, nav.selection == nil, let d = store.devices.first { nav.selection = .grid(d.id) }
            // 摺疊成單欄時，左側選的是單一攝影機：改成「該 DVR 的分割畫面 → 這支攝影機」，
            // 按返回回到分割畫面（而不是直接回首頁）
            if !s, case .camera(let ref) = nav.selection {
                let current = nav.liveChannel.flatMap { $0.deviceID == ref.deviceID ? $0 : nil } ?? ref
                pendingPath = [.live(current)] + nav.path
                nav.keepFullScreen = true   // 換完路徑才恢復
                nav.selection = .grid(ref.deviceID)
            }
        }
        .onChange(of: store.devices.map(\.id)) { _, ids in
            // 選取的 DVR 被刪除
            let current: UUID? = switch nav.selection {
            case .grid(let id): id
            case .camera(let ref): ref.deviceID
            case .custom, nil: nil
            }
            if let current, !ids.contains(current) { nav.selection = split ? ids.first.map { .grid($0) } : nil }
            if ids.isEmpty { editMode = .inactive }
        }
        .onChange(of: store.customViews.map(\.id)) { _, ids in
            // 正在看的自訂畫面被刪除（可能是其他裝置刪的）
            if let id = nav.customID, !ids.contains(id) { nav.selection = split ? store.devices.first.map { .grid($0.id) } : nil }
        }
        .sheet(item: $viewEditor) { v in
            CustomViewEditor(view: v) { if store.customView(v.id) == nil { nav.selection = .custom($0.id) } }
        }
        .alert("刪除「\(removingView?.name ?? "")」？", isPresented: Binding(get: { removingView != nil }, set: { if !$0 { removingView = nil } }),
               presenting: removingView) { v in
            Button("刪除", role: .destructive) { store.deleteCustomView(v.id) }
            Button("取消", role: .cancel) {}
        } message: { _ in
            Text(store.sync.enabled ? "會從所有開啟 iCloud 同步的裝置刪除這個畫面，不會影響 DVR 或錄影。" : "只會刪除這個畫面，不會影響 DVR 或錄影。")
        }
        .sheet(item: $editor) { target in
            DeviceEditorView(target: target)
        }
        .sheet(isPresented: $showSettings) { PhoneSettingsView() }
        .confirmationDialog("刪除這台 DVR？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            presenting: removing) { dev in
            Button("刪除「\(dev.config.name)」", role: .destructive) { store.delete(dev) }
        } message: { dev in
            Text((store.bookmarks.contains(device: dev.id) ? "這台 DVR 的錄影書籤也會一起刪除。" : "") + (store.sync.enabled ? "會從所有開啟 iCloud 同步的裝置刪除這台的設定與密碼，不會影響 DVR 或錄影。" : "只會刪除本 App 中的設定與密碼，不會影響 DVR 或錄影。"))
        }
    }

    /// 設定了「初始畫面」：開啟 App 時直接進入那台 DVR 或自訂畫面（單欄時按返回可回到 DVR 清單）
    private func openStartDevice() {
        guard !appliedStart else { return }
        appliedStart = true
        guard let id = PhoneSettings.startID else { return }
        if device(id) != nil { nav.selection = .grid(id) } else if store.customView(id) != nil { nav.selection = .custom(id) }
    }

    private func open(_ item: WideItem, path p: [PhoneRoute]) {
        if nav.selection == item { nav.path = p } else { pendingPath = p; nav.selection = item }
    }

    private func device(_ id: UUID) -> DeviceModel? { store.devices.first { $0.id == id } }

    // MARK: - 左側

    private var sidebar: some View {
        List(selection: $nav.selection) {
            // 有自訂畫面時放最上面（分欄時 DVR 的頻道很多，放下面會找不到）；還沒有時，新增的按鈕放在最後
            if !store.customViews.isEmpty { customSection }
            if split {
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
                                    HStack(spacing: 16) {
                                        Button("重新連線") { dev.reconnect(retryLogin: true) }
                                        Button("編輯…") { editor = .edit(dev.config) }   // 例如 iCloud 同步來的 DVR 還沒有密碼
                                    }
                                    .font(.caption)
                                    .buttonStyle(.borderless)
                                }
                            }
                            .selectionDisabled()
                        }
                        // 收起時仍留「所有畫面」與連線狀態，不用展開就能看這台
                        if !collapsed.contains(dev.id) {
                            ForEach(dev.orderedChannels, id: \.id) { ch in
                                channelRow(dev, ch)
                            }
                        }
                    } header: {
                        deviceHeader(dev)
                    }
                }
            } else {
                Section {
                    ForEach(store.devices) { device in
                        if editMode.isEditing {
                            // 編輯模式：點一下打開設定
                            Button { editor = .edit(device.config) } label: {
                                HStack {
                                    DeviceRow(device: device)
                                    Spacer()
                                    Image(systemName: "pencil").foregroundStyle(.secondary)
                                }
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .selectionDisabled()
                        } else {
                            DeviceRow(device: device)
                                .tag(WideItem.grid(device.id))
                                .swipeActions {
                                    Button("刪除", role: .destructive) { store.delete(device) }
                                    Button("編輯") { editor = .edit(device.config) }.tint(.blue)
                                }
                        }
                    }
                    .onMove { store.move(from: $0, to: $1) }
                    .onDelete { idx in idx.map { store.devices[$0] }.forEach(store.delete) }
                } header: {
                    if !store.customViews.isEmpty { Text("DVR") }
                }
            }
            if store.customViews.isEmpty, !store.devices.isEmpty { Section { addViewButton } }
        }
        .modifier(PhoneListStyle(split: split))
        .environment(\.editMode, $editMode)
        .overlay {
            if store.devices.isEmpty {
                ContentUnavailableView {
                    Label("尚未加入 DVR", systemImage: "video.badge.plus")
                } description: {
                    Text("點右上角的「＋」輸入 DVR 的位址與帳號。")
                } actions: {
                    Button("加入 DVR") { editor = .new }.buttonStyle(.glassProminent)
                }
            }
        }
        .navigationTitle("DVR Viewer")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("加入 DVR", systemImage: "plus") { editor = .new }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("設定", systemImage: "gearshape") { showSettings = true }
            }
            if !split && !store.devices.isEmpty {
                ToolbarItem(placement: .topBarLeading) {
                    Button(editMode.isEditing ? "完成" : "編輯") {
                        withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                    }
                }
            }
        }
    }

    // MARK: 自訂畫面

    private var customSection: some View {
        Section("自訂畫面") {
            ForEach(store.customViews) { v in
                if editMode.isEditing {
                    Button { viewEditor = v } label: {
                        HStack {
                            CustomViewRow(view: v, compact: split)
                            Spacer()
                            Image(systemName: "pencil").foregroundStyle(.secondary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .selectionDisabled()
                } else {
                    CustomViewRow(view: v, compact: split)
                        .tag(WideItem.custom(v.id))
                        .swipeActions {
                            Button("刪除", role: .destructive) { store.deleteCustomView(v.id) }
                            Button("編輯") { viewEditor = v }.tint(.blue)
                        }
                        .contextMenu {
                            Button { viewEditor = v } label: { Label("編輯", systemImage: "pencil") }
                            Button(role: .destructive) { removingView = v } label: { Label("刪除", systemImage: "trash") }
                        }
                }
            }
            .onMove { store.moveCustomViews(from: $0, to: $1) }
            .onDelete { idx in idx.map { store.customViews[$0].id }.forEach(store.deleteCustomView) }
            if !editMode.isEditing { addViewButton }
        }
    }

    private var addViewButton: some View {
        Button { viewEditor = CustomView(name: "") } label: {
            Label("新增自訂畫面", systemImage: "plus.square.on.square")
        }
        .selectionDisabled()
    }

    private func channelRow(_ dev: DeviceModel, _ ch: DVRChannel) -> some View {
        let ref = CameraRef(deviceID: dev.id, channelID: ch.id)
        let on = dev.isOnline(ch.id)
        let empty = dev.isEmpty(ch.id)
        // 右側正在看這支（從分割畫面點進去、回放、左右滑換到這支），但左側選取停在別處：另外標出來
        let watching = nav.watching == ref && nav.selection != .camera(ref)
        let playback = switch nav.path.last {
        case .playback, .playbackGroup: true
        default: false
        }
        return Label {
            HStack {
                Text(dev.displayName(ch.id))
                    .foregroundStyle(watching ? Color.accentColor : (on && !empty ? .primary : .secondary))
                    .fontWeight(watching ? .semibold : .regular)
                if empty { Text("無影像").font(.caption2).foregroundStyle(.tertiary) }
                Spacer(minLength: 4)
                if watching {
                    Image(systemName: playback ? "clock.arrow.circlepath" : "eye")
                        .font(.caption).foregroundStyle(Color.accentColor)
                }
            }
        } icon: {
            Image(systemName: on && !empty ? "video.fill" : "video.slash")
                .foregroundStyle(on && !empty ? Color.accentColor : .secondary)
        }
        .listRowBackground(watching ? RoundedRectangle(cornerRadius: 26).fill(Color.accentColor.opacity(0.12)).padding(.horizontal, 10) : nil)
        .tag(WideItem.camera(ref))
        .selectionDisabled(!on)
        .accessibilityValue(on ? (watching ? (playback ? "回放中" : "觀看中") : "") : "離線")
        .contextMenu {
            Button { nav.selection = .camera(ref) } label: { Label("即時影像", systemImage: "video") }
                .disabled(!on)
            Button { open(.camera(ref), path: [.playback(ref)]) } label: {
                Label("錄影回放", systemImage: "clock.arrow.circlepath")
            }
        }
    }

    private var collapsed: Set<UUID> {
        get { Set(collapsedIDs.split(separator: ",").compactMap { UUID(uuidString: String($0)) }) }
        nonmutating set { collapsedIDs = newValue.map(\.uuidString).sorted().joined(separator: ",") }
    }

    private func deviceHeader(_ dev: DeviceModel) -> some View {
        HStack(spacing: 6) {
            CollapseButton(title: dev.config.name, expanded: !collapsed.contains(dev.id)) {
                withAnimation(.snappy) { collapsed.formSymmetricDifference([dev.id]) }
            } icon: {
                Circle().fill(statusColor(dev.status)).frame(width: 8, height: 8)
            }
            if dev.status == .online {
                Text("\(dev.online.count)/\(dev.channels.count)")
                    .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
                    .accessibilityLabel("\(dev.online.count) 個頻道在線，共 \(dev.channels.count) 個")
            }
            Menu {
                Button { editor = .edit(dev.config) } label: { Label("編輯", systemImage: "pencil") }
                Button { dev.reconnect(retryLogin: true) } label: { Label("重新連線", systemImage: "arrow.clockwise") }
                if store.devices.count > 1 {
                    Divider()
                    let ids = Set(store.devices.map(\.id))
                    Button { withAnimation(.snappy) { collapsed = ids } } label: { Label("全部收起", systemImage: "chevron.up.2") }
                        .disabled(ids.isSubset(of: collapsed))
                    Button { withAnimation(.snappy) { collapsed = [] } } label: { Label("全部展開", systemImage: "chevron.down.2") }
                        .disabled(ids.isDisjoint(with: collapsed))
                }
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
        switch nav.selection {
        case .grid(let id):
            if let dev = device(id) {
                ChannelGridView(source: .device(dev)).id(id)
            }
        case .camera(let ref):
            if let dev = device(ref.deviceID) {
                // 左右滑切換攝影機時，左側選取跟著移動
                LiveView(device: dev, channelID: ref.channelID,
                         onChange: { nav.selection = .camera($0) })
                    .id(ref)
            }
        case .custom(let id):
            if let v = store.customView(id) {
                ChannelGridView(source: .custom(v)).id(id)
            }
        case nil:
            ContentUnavailableView("選擇左側的 DVR 或攝影機", systemImage: "sidebar.left")
        }
    }
}

/// 分欄時用側邊欄樣式，單欄維持原本的分組清單
private struct PhoneListStyle: ViewModifier {
    let split: Bool
    func body(content: Content) -> some View {
        if split { content.listStyle(.sidebar) } else { content.listStyle(.insetGrouped) }
    }
}

/// 單欄與分欄共用的導覽目的地
struct PhoneDestination: View {
    @Environment(PhoneStore.self) private var store
    let route: PhoneRoute

    var body: some View {
        switch route {
        case .device(let id):
            if let device = device(id) { ChannelGridView(source: .device(device)) }
        case .live(let ref):
            if let device = device(ref.deviceID) { LiveView(device: device, channelID: ref.channelID) }
        case .playback(let ref):
            if let device = device(ref.deviceID) { PlaybackView(device: device, channelID: ref.channelID) }
        case .playbackGroup(let refs):
            let list = refs.filter { device($0.deviceID) != nil }
            if let first = list.first, let device = device(first.deviceID) {
                PlaybackView(device: device, channelID: first.channelID, group: list)
            }
        case .bookmark(let b):
            if let device = device(b.camera.deviceID) { PlaybackView(device: device, channelID: b.camera.channelID, bookmark: b) }
        }
    }

    private func device(_ id: UUID) -> DeviceModel? { store.devices.first { $0.id == id } }
}

/// 清單區段的標題：點一下收起／展開
struct CollapseButton<Icon: View>: View {
    let title: String
    let expanded: Bool
    let action: () -> Void
    @ViewBuilder var icon: Icon

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                icon.accessibilityHidden(true)
                Text(title)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .rotationEffect(.degrees(expanded ? 90 : 0))
                Spacer(minLength: 0)
            }
            .frame(minHeight: 32)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(expanded ? "已展開" : "已收起")
    }
}

/// 清單上的自訂畫面。分欄的側邊欄只顯示名稱，和攝影機的列高一致
private struct CustomViewRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title2) private var iconWidth: CGFloat = 32
    let view: CustomView
    let compact: Bool

    var body: some View {
        if compact {
            Label(view.name, systemImage: "rectangle.3.group")
        } else {
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
            layout {
                Image(systemName: "rectangle.3.group")
                    .font(.title2).foregroundStyle(.secondary)
                    .frame(width: iconWidth)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(view.name).font(.headline)
                    Text("\(view.cameras.count) 支攝影機").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
        }
    }
}

private struct DeviceRow: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .title2) private var iconWidth: CGFloat = 32
    @ScaledMetric(relativeTo: .caption) private var dotSize: CGFloat = 8
    let device: DeviceModel

    var body: some View {
        // 輔助使用大字級：圖示放上面、文字獨佔整列（並排時圖示會壓到名稱）
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            Image(systemName: "server.rack")
                .font(.title2)
                .foregroundStyle(.secondary)
                .frame(width: iconWidth)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(device.config.name).font(.headline)
                HStack(spacing: 6) {
                    Circle().fill(statusColor).frame(width: dotSize, height: dotSize)
                        .accessibilityHidden(true)
                    Text(statusText)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var statusText: String {
        if device.status == .online { return "已連線・\(device.channels.count) 個頻道" }
        return device.status.text
    }

    private var statusColor: Color {
        switch device.status {
        case .online: return .green
        case .connecting: return .orange
        case .error: return .red
        case .disconnected: return .gray
        }
    }
}

enum EditorTarget: Identifiable {
    case new
    case edit(DeviceConfig)

    var id: String {
        switch self {
        case .new: return "new"
        case .edit(let c): return c.id.uuidString
        }
    }
}
