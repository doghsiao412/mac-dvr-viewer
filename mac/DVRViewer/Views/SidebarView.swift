import DVRKit
import SwiftUI

struct SidebarView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.openWindow) private var openWindow
    @EnvironmentObject private var updater: UpdaterModel
    @Binding var editor: DeviceEditorTarget?
    @State private var removing: DeviceModel?
    /// 反白的頻道：跟著目前選取的攝影機；也可用方向鍵移動、Return 開啟，滑鼠單擊直接開啟
    @State private var selection: CameraRef?
    /// 從側邊欄開啟後，畫面選取到的攝影機。自訂畫面放入後會跳到下一格，反白仍留在剛點的那支
    @State private var settled: CameraRef?

    var body: some View {
        List(selection: $selection) {
            ForEach(store.devices) { dev in
                Section(isExpanded: Binding(get: { store.isExpanded(dev.id) },
                                            set: { store.setExpanded(dev.id, $0) })) {
                    if dev.needsPassword {
                        // 從其他 Mac 同步過來、這台還沒有密碼：點一下直接輸入
                        Button { editor = .edit(dev.config) } label: {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: "key.fill").foregroundStyle(.orange)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("這台 Mac 尚未輸入密碼").font(.callout)
                                    Text("點這裡輸入密碼").font(.caption).foregroundStyle(.tint)
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.vertical, 2)
                    } else if dev.channels.isEmpty {
                        Text(dev.status == .online ? "沒有頻道" : dev.status.text)
                            .font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)   // 長訊息換行，不截斷
                    }
                    ForEach(dev.orderedChannels) { ch in
                        channelRow(dev: dev, ch: ch)
                    }
                } header: {
                    deviceHeader(dev)
                }
            }
        }
        .listStyle(.sidebar)
        // 點畫面格子、換頁、切換即時／回放時，反白跟著換
        .onChange(of: store.currentRef, initial: true) { _, now in
            if settled == nil || now != settled { selection = now }
            settled = nil
        }
        .onKeyPress(.return) {
            guard let r = selection else { return .ignored }
            activate(r)
            return .handled
        }
        // 左下角：背景檢查發現新版時的提示
        .safeAreaInset(edge: .bottom, spacing: 0) {
            UpdateAvailableBanner(updater: updater)
        }
        .animation(.snappy, value: updater.availableVersion)
        .toolbar {
            ToolbarItem {
                Button { editor = .new } label: { Label("加入 DVR", systemImage: "plus") }
                    .help("加入 DVR")
            }
        }
        .confirmationDialog("移除這台 DVR？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            presenting: removing) { dev in
            Button("移除「\(dev.config.name)」", role: .destructive) { store.remove(dev.id) }
        } message: { dev in
            Text((store.bookmarks.contains { $0.camera.deviceID == dev.id } ? "這台 DVR 的錄影書籤也會一起刪除。" : "") + (store.cloud.enabled ? "會從所有開啟 iCloud 同步的裝置移除這台的設定與密碼，不會影響 DVR 或錄影。" : "只會移除本 App 中的設定與 Keychain 密碼，不會影響 DVR 或錄影。"))
        }
    }

    private func activate(_ ref: CameraRef) {
        selection = ref
        defer { settled = store.currentRef }
        switch store.mode {
        case .live: store.showInLive(ref)
        case .playback: store.showInPlayback(ref)
        }
    }

    private func deviceHeader(_ dev: DeviceModel) -> some View {
        HStack(spacing: 6) {
            Circle()
                .fill(statusColor(dev.status))
                .frame(width: 8, height: 8)
            Text(dev.config.name).font(.headline)
            Spacer()
            if dev.status == .online {
                Text("\(dev.online.count)/\(dev.channels.count)")
                    .font(.caption2).foregroundStyle(.secondary)
                    .help("在線頻道")
            }
        }
        .help(helpText(dev))
        .contextMenu {
            Button("編輯…") { editor = .edit(dev.config) }
            Button("編輯 DVR 順序…") { store.editingDeviceOrder = true }
            Button("重新連線") { dev.reconnect(retryLogin: true) }
            Divider()
            Button("全部收合") { store.setAllExpanded(false) }
            Button("全部展開") { store.setAllExpanded(true) }
            Divider()
            Button("整個畫面切到這台") { store.switchTo(dev.id) }
            Divider()
            Button("移除…", role: .destructive) { removing = dev }
        }
    }

    private func helpText(_ dev: DeviceModel) -> String {
        var s = "\(dev.config.host):\(dev.config.port) — \(dev.status.text)"
        if let i = dev.info { s += "\n\(i.model)  韌體 \(i.firmware)" }
        s += "\n" + dev.transportText
        return s
    }

    private func statusColor(_ s: DeviceModel.Status) -> Color {
        switch s {
        case .online: return .green
        case .connecting: return .yellow
        case .disconnected: return .gray
        case .error: return .red
        }
    }

    @ViewBuilder
    private func channelRow(dev: DeviceModel, ch: DVRChannel) -> some View {
        let ref = CameraRef(deviceID: dev.id, channelID: ch.id)
        let online = dev.isOnline(ch.id)
        let empty = dev.isEmpty(ch.id)
        let selected = store.mode == .playback ? store.playbackGrid.contains(ref)
            : store.gridSlots.prefix(store.gridLayout).contains(ref)
        // 不用 Button：List 中的 Button 會吃掉滑鼠拖曳，無法拖到即時畫面
        HStack {
            ChannelIcon(active: online && !empty)
            Text(dev.displayName(ch.id))
                .foregroundStyle(online && !empty ? .primary : .secondary)
            if empty {
                // 沒接攝影機：DVR 分割畫面會略過（仍可點開或拖到自訂畫面）
                Text("無影像").font(.caption2).foregroundStyle(.tertiary)
            }
            Spacer()
            if selected {
                Image(systemName: store.mode == .playback ? "checkmark" : "eye")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .contentShape(Rectangle())
        .tag(ref)
        .onTapGesture { activate(ref) }
        // 旁白：讀成按鈕，啟動時與單擊相同
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(online ? (empty ? "無影像" : (selected ? "顯示中" : "")) : "離線")
        .accessibilityAction { activate(ref) }
        .accessibilityAction(named: "放大") { store.openSingle(ref) }
        .accessibilityAction(named: "重新命名") { store.renaming = ref }
        // 雙擊直接放大這支攝影機（單擊照常立即生效，不會被延遲）；重新命名在右鍵選單
        .simultaneousGesture(TapGesture(count: 2).onEnded { store.openSingle(ref) })
        .padding(.vertical, 2)
        .listRowBackground(selected ? Color.accentColor.opacity(0.15) : Color.clear)
        .draggable(ref.token) {
            Label(dev.displayName(ch.id), systemImage: "video").padding(6)
        }
        .dropDestination(for: String.self) { items, _ in
            guard let t = items.first, let src = CameraRef(token: t), src != ref else { return false }
            store.moveChannel(src, before: ref)
            return true
        }
        .contextMenu {
            Button("在即時畫面顯示") { store.mode = .live; store.showInLive(ref) }
            Button("回放錄影") { store.mode = .playback; store.showInPlayback(ref) }
            Button("在新視窗開啟") { openWindow(id: "camera", value: ref) }
            Divider()
            Button("重新命名…") { store.renaming = ref }
        }
    }
}

/// 頻道圖示：藍底反白時改用白色，其餘用強調色
private struct ChannelIcon: View {
    @Environment(\.backgroundProminence) private var prominence
    let active: Bool

    var body: some View {
        Image(systemName: active ? "video.fill" : "video.slash")
            .foregroundStyle(prominence == .increased ? AnyShapeStyle(.white)
                             : active ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.secondary))
            .frame(width: 18)
    }
}
