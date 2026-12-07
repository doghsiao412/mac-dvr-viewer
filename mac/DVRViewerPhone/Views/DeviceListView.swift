import DVRKit
import SwiftUI

/// 首頁：已加入的 DVR。iPhone Duo 展開內螢幕時改成左右分欄（`WideRootView`）
struct DeviceListView: View {
    @Environment(PhoneStore.self) private var store
    @State private var editor: EditorTarget?
    @State private var editMode: EditMode = .inactive

    var body: some View {
        // 寬而且夠高（iPhone Duo 展開內螢幕約 951×669 pt）才用左右分欄；
        // 一般 iPhone 橫放雖然寬，但高度只有約 430 pt，維持原本的單欄（單頻道可全螢幕）
        GeometryReader { geo in
            if geo.size.width >= 700 && geo.size.height >= 500 {
                WideRootView()
            } else {
                narrow
            }
        }
    }

    /// 單欄版面（iPhone、iPhone Duo 外螢幕）
    private var narrow: some View {
        NavigationStack {
            List {
                ForEach(store.devices) { device in
                    if editMode.isEditing {
                        // 編輯模式：點一下打開設定（連結在編輯模式下不能點）
                        Button { editor = .edit(device.config) } label: {
                            HStack {
                                DeviceRow(device: device)
                                Spacer()
                                Image(systemName: "pencil").foregroundStyle(.secondary)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    } else {
                        NavigationLink(value: device.id) {
                            DeviceRow(device: device)
                        }
                        .swipeActions {
                            Button("刪除", role: .destructive) { store.delete(device) }
                            Button("編輯") { editor = .edit(device.config) }.tint(.blue)
                        }
                    }
                }
                .onMove { store.move(from: $0, to: $1) }
                .onDelete { idx in idx.map { store.devices[$0] }.forEach(store.delete) }
            }
            .environment(\.editMode, $editMode)
            .onChange(of: store.devices.isEmpty) { _, empty in if empty { editMode = .inactive } }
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
            .navigationDestination(for: UUID.self) { id in
                if let device = store.devices.first(where: { $0.id == id }) {
                    ChannelGridView(device: device)
                }
            }
            .navigationDestination(for: PhoneRoute.self) { route in
                switch route {
                case .live(let ref):
                    if let device = store.devices.first(where: { $0.id == ref.deviceID }) {
                        LiveView(device: device, channelID: ref.channelID)
                    }
                case .playback(let ref):
                    if let device = store.devices.first(where: { $0.id == ref.deviceID }) {
                        PlaybackView(device: device, channelID: ref.channelID)
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("加入 DVR", systemImage: "plus") { editor = .new }
                }
                if !store.devices.isEmpty {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(editMode.isEditing ? "完成" : "編輯") {
                            withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                        }
                    }
                }
            }
            .sheet(item: $editor) { target in
                DeviceEditorView(target: target)
            }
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
