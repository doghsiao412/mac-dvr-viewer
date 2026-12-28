import DVRKit
import SwiftUI

/// 書籤清單（回放頁「書籤」按鈕的彈出面板）：所有 DVR、所有日期的書籤，新的在上面。
/// 點一下跳到該攝影機的那個時間；時間以各台 DVR 的時區顯示。
struct BookmarkListView: View {
    @Environment(AppStore.self) private var store

    /// 目前回放的攝影機（篩選用）
    let ref: CameraRef?
    /// 目前有播放位置可以加書籤
    let canAdd: Bool
    /// 在目前的播放位置加書籤，回傳新加的（或原本就在那裡的）書籤
    let onAdd: () -> Bookmark?
    let onPick: (Bookmark) -> Void

    @State private var onlyCurrent = false
    @State private var editing: UUID?
    @State private var draft = ""
    @State private var deleted: Bookmark?
    @FocusState private var noteFocused: Bool

    private var shown: [Bookmark] {
        store.visibleBookmarks
            .filter { !onlyCurrent || $0.camera == ref }
            .sorted { $0.time > $1.time }
    }

    private struct Day: Identifiable {
        let id: String
        var items: [Bookmark]
    }

    /// 依 DVR 當地的日期分組
    private var days: [Day] {
        var out: [Day] = []
        for b in shown {
            let title = b.time.formatted(.dateTime.year().month().day().weekday().inZone(zone(b)))
            if let i = out.firstIndex(where: { $0.id == title }) { out[i].items.append(b) } else { out.append(Day(id: title, items: [b])) }
        }
        return out
    }

    private func zone(_ b: Bookmark) -> TimeZone {
        (store.device(b.camera.deviceID)?.timeZone ?? .device).timeZone(for: b.time)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("書籤").font(.headline)
                if !shown.isEmpty {
                    Text("\(shown.count) 筆").foregroundStyle(.secondary).font(.callout)
                }
                Spacer()
                Picker("攝影機", selection: $onlyCurrent) {
                    Text("全部攝影機").tag(false)
                    Text("目前攝影機").tag(true)
                }
                .labelsHidden().fixedSize()
                Button("加入書籤", systemImage: "plus") {
                    if let b = onAdd() { beginEditing(b) }
                }
                .disabled(!canAdd)
                .help("在目前播放的時間加入書籤（B）")
            }
            .padding(12)
            Divider()

            if shown.isEmpty {
                empty
            } else {
                ScrollViewReader { proxy in
                    List {
                        ForEach(days) { day in
                            Section(day.id) {
                                ForEach(day.items) { row($0).id($0.id) }
                            }
                        }
                    }
                    .listStyle(.plain)
                    .onChange(of: editing) { _, id in if let id { proxy.scrollTo(id) } }
                }
            }

            if let d = deleted {
                Divider()
                HStack {
                    Text("已刪除書籤").foregroundStyle(.secondary)
                    Spacer()
                    Button("復原") { store.restoreBookmark(d); deleted = nil }
                }
                .font(.callout)
                .padding(.horizontal, 12).padding(.vertical, 8)
            }
        }
        .frame(width: 400, height: 440)
        .onDisappear { commit() }   // 沒按 Return 就關掉面板：備註照樣儲存
    }

    @ViewBuilder private func row(_ b: Bookmark) -> some View {
        HStack(spacing: 10) {
            if editing == b.id {
                VStack(alignment: .leading, spacing: 4) {
                    summary(b)
                    TextField("備註", text: $draft)
                        .textFieldStyle(.roundedBorder)
                        .focused($noteFocused)
                        .onSubmit { commit() }
                        .onAppear { noteFocused = true }
                }
                Button("完成") { commit() }
            } else {
                Button { commit(); onPick(b) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        summary(b)
                        if !b.note.isEmpty { Text(b.note).font(.callout).lineLimit(3) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("跳到這個時間播放")
                Button("編輯備註", systemImage: "pencil") { beginEditing(b) }
                    .help("編輯備註")
                Button("刪除書籤", systemImage: "trash") { delete(b) }
                    .help("刪除書籤")
            }
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .padding(.vertical, 3)
        .contextMenu {
            Button("編輯備註") { beginEditing(b) }
            Button("刪除書籤", role: .destructive) { delete(b) }
        }
    }

    private func summary(_ b: Bookmark) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            // 先轉成文字：Text(_:format:) 的時區取自環境（目前回放的 DVR），其他 DVR 的書籤會顯示錯
            Text(b.time.formatted(.dateTime.hour().minute().second().inZone(zone(b))))
                .font(.body.monospacedDigit().weight(.medium))
            Text(cameraText(b)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
    }

    private func cameraText(_ b: Bookmark) -> String {
        let camera = store.name(of: b.camera)
        guard store.devices.count > 1, let dev = store.device(b.camera.deviceID) else { return camera }
        return "\(camera)・\(dev.config.name)"
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "bookmark").font(.largeTitle).foregroundStyle(.secondary)
            Text(onlyCurrent ? "這支攝影機還沒有書籤" : "還沒有書籤").font(.headline)
            Text("回放時看到要記住的畫面，按 B 或「加入書籤」，之後點一下就能跳回那個時間。書籤只記時間，不會保存錄影；要留下影片請用「下載」。")
                .font(.caption).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func beginEditing(_ b: Bookmark) {
        commit()
        draft = b.note
        editing = b.id
    }

    private func commit() {
        guard let id = editing else { return }
        store.setBookmarkNote(id, draft)
        editing = nil
    }

    private func delete(_ b: Bookmark) {
        commit()
        deleted = store.bookmarks.first { $0.id == b.id }   // 含剛存下的備註
        store.deleteBookmark(b.id)
    }
}
