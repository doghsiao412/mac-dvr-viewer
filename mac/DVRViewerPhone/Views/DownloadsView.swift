import Photos
import SwiftUI

/// 下載項目：下載中與已下載的錄影。點一下播放；左滑或「選取」刪除、分享。
struct DownloadsView: View {
    @Environment(DownloadLibrary.self) private var library
    @State private var playing: DownloadItem?
    @State private var editMode: EditMode = .inactive
    @State private var selection: Set<UUID> = []
    @State private var removing: Set<UUID> = []
    @State private var message: String?
    @State private var visible = false
    @State private var awake = UUID()

    private var waiting: [DownloadItem] { library.items.filter { !$0.isDone } }
    private var done: [DownloadItem] { library.items.filter(\.isDone) }

    /// 依錄影日期分組，新的在前
    private var days: [(title: String, items: [DownloadItem])] {
        var out: [(title: String, items: [DownloadItem])] = []
        for i in done.sorted(by: { $0.start > $1.start }) {
            if out.last?.title == i.dayText { out[out.count - 1].items.append(i) } else { out.append((i.dayText, [i])) }
        }
        return out
    }

    private var selectedURLs: [URL] { done.filter { selection.contains($0.id) }.map(library.videoURL) }

    var body: some View {
        List(selection: $selection) {
            if !waiting.isEmpty {
                Section {
                    ForEach(waiting) { item in
                        PendingRow(item: item)
                            .swipeActions { deleteButton(item) }
                            .contextMenu { deleteButton(item) }
                    }
                } header: {
                    Text(library.pending.isEmpty ? "未完成" : "下載中")
                } footer: {
                    if !library.pending.isEmpty {
                        Text(library.continuesInBackground
                             ? "切到其他 App 或鎖定螢幕時會繼續下載，進度顯示在鎖定畫面。請不要從 App 切換器滑掉 DVR Viewer，否則會中斷。"
                             : "可以離開這個畫面，下載會繼續。切到其他 App 或鎖定螢幕約 30 秒後會暫停，回來時自動重新下載。")
                    }
                }
            }
            ForEach(days, id: \.title) { day in
                Section(day.title) {
                    ForEach(day.items) { row($0) }
                }
            }
            if !done.isEmpty {
                Section {} footer: {
                    Text("\(done.count) 段影片，共 \(DownloadItem.sizeText(library.totalBytes))。影片只存在這台裝置，刪除 App 時會一併刪除。")
                }
            }
        }
        .listStyle(.insetGrouped)
        .environment(\.editMode, $editMode)
        .overlay {
            if library.items.isEmpty {
                ContentUnavailableView("還沒有下載項目", systemImage: "arrow.down.circle",
                                       description: Text("在錄影回放畫面按「下載」，影片會存到這裡。"))
            }
        }
        // 選取數量放標題：放在底部工具列時，iPhone Duo 會單獨浮在清單上擋住內容
        .navigationTitle(!editMode.isEditing ? "下載項目" : selection.isEmpty ? "選取項目" : "已選 \(selection.count) 段")
        .navigationBarTitleDisplayMode(.large)   // iPad 的分頁標籤會佔掉小標題的位置
        .toolbar { toolbar }
        .fullScreenCover(item: $playing) { ClipPlayerView(item: $0) }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {}
        // 看著下載進度時不要自動鎖定（系統沒有接手時，鎖定後會暫停下載）
        .onChange(of: visible && !library.pending.isEmpty, initial: true) { _, on in ScreenAwake.set(awake, on) }
        .onAppear { visible = true }
        .onDisappear { visible = false }
        .onChange(of: library.items.isEmpty) { _, empty in if empty { editMode = .inactive } }
    }

    @ViewBuilder private func row(_ item: DownloadItem) -> some View {
        let content = ClipRow(item: item, thumbnail: library.thumbnailURL(item), revision: library.thumbnailRevision)
        if editMode.isEditing {
            content   // 選取模式：點整列是勾選
        } else {
            Button { playing = item } label: { content }
                .buttonStyle(.plain)
                .accessibilityHint("播放")
                .swipeActions { deleteButton(item) }
                .contextMenu { menu(item) }
                .modifier(DeleteConfirmation(removing: $removing, active: removing == [item.id]) { delete(removing) })
        }
    }

    @ViewBuilder private func menu(_ item: DownloadItem) -> some View {
        Button { playing = item } label: { Label("播放", systemImage: "play") }
        ShareLink(item: library.videoURL(item)) { Label("分享或存到檔案", systemImage: "square.and.arrow.up") }
        Button { save(item) } label: { Label("儲存到照片", systemImage: "photo.on.rectangle") }
        Divider()
        deleteButton(item)
    }

    private func deleteButton(_ item: DownloadItem) -> some View {
        Button {
            if item.isDone { removing = [item.id] } else { delete([item.id]) }   // 沒有影片可失去，不用確認
        } label: {
            Label(item.isPending ? "取消下載" : "刪除", systemImage: item.isPending ? "xmark" : "trash")
        }
        .tint(.red)
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        if !library.items.isEmpty {
            ToolbarItem(placement: .topBarTrailing) {
                Button(editMode.isEditing ? "完成" : "選取") {
                    withAnimation { editMode = editMode.isEditing ? .inactive : .active }
                    selection = []
                }
            }
        }
        if editMode.isEditing {
            ToolbarItemGroup(placement: .bottomBar) {
                ShareLink(items: selectedURLs) { Label("分享", systemImage: "square.and.arrow.up") }
                    .disabled(selectedURLs.isEmpty)
                Spacer()
                Button("刪除", systemImage: "trash", role: .destructive) { removing = selection }
                    .disabled(selection.isEmpty)
                    .modifier(DeleteConfirmation(removing: $removing, active: !removing.isEmpty) { delete(removing) })
            }
        }
    }

    private func delete(_ ids: Set<UUID>) {
        withAnimation { library.delete(ids) }
        selection.subtract(ids)
        removing = []   // 那一列已經不在了，確認框不會自己清掉
    }

    private func save(_ item: DownloadItem) {
        Task { message = await PhotoSaver.save(library.videoURL(item)) }
    }
}

/// 刪除前的確認。附在觸發的按鈕或那一列上：iPad 會從該處彈出（附在整個清單會跑到側邊欄上）
private struct DeleteConfirmation: ViewModifier {
    @Binding var removing: Set<UUID>
    let active: Bool
    let onDelete: () -> Void

    func body(content: Content) -> some View {
        content.confirmationDialog("刪除 \(removing.count) 段影片？", isPresented: Binding(get: { active }, set: { if !$0 { removing = [] } }),
                                   titleVisibility: .visible) {
            Button("刪除", role: .destructive, action: onDelete)
        } message: {
            Text("會從這台裝置刪除，不影響 DVR 裡的錄影，也不影響已存到「照片」或分享出去的影片。")
        }
    }
}

/// 下載中、排隊中或失敗的一列
private struct PendingRow: View {
    let item: DownloadItem
    @Environment(DownloadLibrary.self) private var library

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.cameraName).font(.headline)
            Text("\(item.start.formatted(.dateTime.month().day().inZone(item.timeZone)))　\(item.timeRangeText)")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            switch item.state {
            case .running:
                let p = library.progress[item.id] ?? .init()
                ProgressView(value: p.fraction)
                Text(p.bytes == 0 ? "連線中…" : "\(Int(p.fraction * 100))%・\(DownloadItem.sizeText(p.bytes))")
                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            case .failed(let e):
                HStack(alignment: .firstTextBaseline) {
                    Label(e, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.red)
                    Spacer()
                    Button("重新下載") { library.retry(item) }
                        .buttonStyle(.bordered).controlSize(.small)
                }
            case .queued, .done:
                Text("排隊中").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 2)
    }
}

private struct ClipRow: View {
    let item: DownloadItem
    let thumbnail: URL
    /// 補做縮圖後會改變，沒有縮圖的列再讀一次
    let revision: Int
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var image: UIImage?

    var body: some View {
        // 輔助使用大字級：縮圖放上面，文字獨佔整列
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 12))
        layout {
            Color.black
                .overlay {
                    if let image {
                        Image(uiImage: image).resizable().scaledToFit()
                    } else {
                        Image(systemName: "film").foregroundStyle(.white.opacity(0.5))
                    }
                }
                .frame(width: 112, height: 63)
                .clipShape(.rect(cornerRadius: 8))
                .overlay(alignment: .bottomTrailing) {
                    Text(DownloadItem.durationText(item.duration))
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4).padding(.vertical, 1)
                        .background(.black.opacity(0.65), in: .rect(cornerRadius: 4))
                        .padding(4)
                }
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.cameraName).font(.headline).lineLimit(2)
                Text(item.timeRangeText).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    .lineLimit(typeSize.isAccessibilitySize ? nil : 1).minimumScaleFactor(0.75)
                Text("\(item.deviceName)・\(DownloadItem.sizeText(item.bytes))").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .task(id: image == nil ? revision : -1) { if image == nil { image = await UIImage(contentsOfFile: thumbnail.path(percentEncoded: false))?.byPreparingForDisplay() } }
    }
}

/// 把影片加入「照片」，回傳要顯示給使用者的結果
enum PhotoSaver {
    static func save(_ url: URL) async -> String {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            return "沒有「照片」的加入權限，請到「設定 → DVR Viewer → 照片」開啟。"
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                _ = PHAssetCreationRequest.creationRequestForAssetFromVideo(atFileURL: url)
            }
            return "已儲存到「照片」。"
        } catch {
            return "儲存失敗：\(error.localizedDescription)"
        }
    }
}
