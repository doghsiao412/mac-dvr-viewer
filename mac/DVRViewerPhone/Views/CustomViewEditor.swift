import DVRKit
import SwiftUI

/// 新增／編輯自訂畫面：取名、從各台 DVR 點選攝影機（依點選先後排列）、拖曳調整順序
struct CustomViewEditor: View {
    @Environment(PhoneStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    private let original: CustomView
    private let onSave: (CustomView) -> Void
    @State private var name: String
    @State private var cameras: [CameraRef]
    /// 選擇與排序分開兩頁：放在一起的話，每勾一支上面就多一列，下面的頻道會往下移，連點容易點錯
    @State private var ordering = false
    /// 收起頻道的 DVR
    @State private var collapsed: Set<UUID> = []
    @FocusState private var naming: Bool

    /// 儲存前先呼叫 `onSave`，外層還看得出是新增或修改
    init(view: CustomView, onSave: @escaping (CustomView) -> Void = { _ in }) {
        original = view
        self.onSave = onSave
        _name = State(initialValue: view.name)
        _cameras = State(initialValue: view.cameras)
    }

    private var isNew: Bool { store.customView(original.id) == nil }
    private var full: Bool { cameras.count >= CustomView.maxSlots }
    private var defaultName: String { "自訂畫面 \(store.customViews.count + 1)" }

    var body: some View {
        NavigationStack {
            List {
                Section("名稱") {
                    TextField(isNew ? defaultName : original.name, text: $name)
                        .focused($naming)
                        .submitLabel(.done)
                        .onSubmit { naming = false }
                }
                Section {
                    Picker("編輯", selection: $ordering) {
                        Text("選擇攝影機").tag(false)
                        Text("調整順序").tag(true)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                } footer: {
                    Text("已選 \(cameras.count) 支，最多 \(CustomView.maxSlots) 支。" + (ordering && cameras.count > 1 ? "按住右側的把手拖曳，調整順序。" : ""))
                }
                if ordering { orderSection } else { channelSections }
            }
            .environment(\.editMode, .constant(.active))   // 直接顯示拖曳把手
            .navigationTitle(isNew ? "新增自訂畫面" : "編輯自訂畫面")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("儲存") { save() }.disabled(cameras.isEmpty)
                }
            }
        }
    }

    private var orderSection: some View {
        Section {
            if cameras.isEmpty {
                Text("還沒有選擇攝影機。").foregroundStyle(.secondary)
            }
            ForEach(cameras, id: \.self) { ref in
                VStack(alignment: .leading, spacing: 2) {
                    Text(store.device(ref.deviceID)?.displayName(ref.channelID) ?? "攝影機")
                    Text(store.device(ref.deviceID)?.config.name ?? "這台裝置還沒有這台 DVR")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
            }
            .onMove { cameras.move(fromOffsets: $0, toOffset: $1) }
            .onDelete { cameras.remove(atOffsets: $0) }
        }
    }

    private var channelSections: some View {
        ForEach(store.devices) { dev in
            let open = !collapsed.contains(dev.id)
            Section {
                if open {
                    if dev.channels.isEmpty {
                        Text(dev.status == .online ? "沒有頻道" : dev.status.text).foregroundStyle(.secondary)
                    }
                    ForEach(dev.orderedChannels, id: \.id) { ch in
                        channelRow(dev, ch)
                    }
                }
            } header: {
                HStack {
                    CollapseButton(title: dev.config.name, expanded: open) {
                        withAnimation(.snappy) { collapsed.formSymmetricDifference([dev.id]) }
                    } icon: {}
                    let n = cameras.count { $0.deviceID == dev.id }
                    if n > 0 { Text("已選 \(n) 支").font(.caption) }
                }
            }
        }
    }

    private func channelRow(_ dev: DeviceModel, _ ch: DVRChannel) -> some View {
        let ref = CameraRef(deviceID: dev.id, channelID: ch.id)
        let position = cameras.firstIndex(of: ref)
        let on = position != nil
        return Button {
            if on { cameras.removeAll { $0 == ref } } else { cameras.append(ref) }
        } label: {
            HStack {
                Text(dev.displayName(ch.id))
                if dev.isEmpty(ch.id) { Text("無影像").font(.caption2).foregroundStyle(.secondary) }
                Spacer()
                // 顯示排在第幾格
                Image(systemName: position.map { "\($0 + 1).circle.fill" } ?? "circle")
                    .foregroundStyle(on ? Color.accentColor : .secondary)
                    .imageScale(.large)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!on && full)
        .accessibilityValue(position.map { "第 \($0 + 1) 格" } ?? "")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func save() {
        // 編輯期間可能收到其他裝置的變更：以現在的版本為底，只換掉名稱與攝影機
        var v = store.customView(original.id) ?? original
        let n = name.trimmingCharacters(in: .whitespaces)
        if !n.isEmpty { v.name = n } else if isNew { v.name = defaultName }
        if cameras != original.cameras { v.setCameras(cameras) }
        onSave(v)
        store.save(v)
        dismiss()
    }
}
