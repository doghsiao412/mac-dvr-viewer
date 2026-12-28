import SwiftUI

/// 書籤清單：所有 DVR、所有日期，新的在上面；點一下跳到那支攝影機的那個時間。
/// - iPhone：從下方拉出的視窗
/// - iPad、iPhone Duo 展開（`panel`）：和 Mac 版一樣從按鈕旁彈出，影像還看得到；可以直接加入、編輯、刪除
///
/// 播放時回放畫面每秒重算好幾次，清單跟著更新會讓點選沒反應，所以只在這幾個值改變時更新
struct BookmarksSheet: View, Equatable {
    /// 目前回放的攝影機（篩選用）
    let ref: CameraRef
    var panel = false
    var panelHeight: CGFloat = 500
    /// 目前有播放位置可以加書籤（`panel` 用）
    var canAdd = false
    var onAdd: () -> Void = {}
    let onPick: (Bookmark) -> Void
    @Environment(PhoneStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var onlyCurrent = false
    @State private var editing: Bookmark?

    nonisolated static func == (a: Self, b: Self) -> Bool { a.ref == b.ref && a.panel == b.panel && a.canAdd == b.canAdd && a.panelHeight == b.panelHeight }

    var body: some View {
        let shown = store.visibleBookmarks(only: onlyCurrent ? ref : nil)
        NavigationStack {
            List {
                ForEach(store.bookmarkDays(shown)) { day in
                    Section(day.id) { ForEach(day.items) { BookmarkRow(bookmark: $0, buttons: panel, editing: $editing, onPick: pick) } }
                }
            }
            .overlay { if shown.isEmpty { empty } }
            .navigationTitle(shown.isEmpty ? "書籤" : "書籤（\(shown.count)）")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if panel {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("加入書籤", action: onAdd).disabled(!canAdd)
                    }
                } else {
                    ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Picker("攝影機", selection: $onlyCurrent) {
                            Text("全部攝影機").tag(false)
                            Text("目前攝影機").tag(true)
                        }
                    } label: {
                        Label("篩選", systemImage: onlyCurrent ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                    }
                }
            }
        }
        .bookmarkNoteEditor($editing)
        .presentationDetents([.medium, .large])
        .frame(width: panel ? 420 : nil, height: panel ? panelHeight : nil)
    }

    private func pick(_ b: Bookmark) {
        onPick(b)
        if !panel { dismiss() }   // 面板留著，可以接著看下一個
    }

    private var empty: some View {
        ContentUnavailableView(onlyCurrent ? "這支攝影機還沒有書籤" : "還沒有書籤", systemImage: "bookmark",
                               description: Text("回放時看到要記住的畫面，按書籤按鈕選「加入書籤」。書籤只記時間，不會保存錄影；要留下影片請用「下載」。"))
    }
}

/// 清單的一列：點一下跳到那個時間，左滑或長按可以加備註、刪除
struct BookmarkRow: View {
    let bookmark: Bookmark
    /// 直接顯示編輯、刪除按鈕（彈出面板）
    var buttons = false
    @Binding var editing: Bookmark?
    let onPick: (Bookmark) -> Void
    @Environment(PhoneStore.self) private var store

    var body: some View {
        HStack(spacing: 4) {
            pickButton
            if buttons {
                Group {
                    Button { editing = bookmark } label: { icon("編輯備註", "pencil").foregroundStyle(.primary) }
                    Button(role: .destructive, action: delete) { icon("刪除書籤", "trash").foregroundStyle(.red) }
                }
                .buttonStyle(.borderless)
            }
        }
        .swipeActions(allowsFullSwipe: false) {
            Button(role: .destructive, action: delete) { Label("刪除", systemImage: "trash") }
            Button { editing = bookmark } label: { Label("備註", systemImage: "pencil") }
        }
        .contextMenu {
            Button { editing = bookmark } label: { Label("編輯備註", systemImage: "pencil") }
            Button(role: .destructive, action: delete) { Label("刪除書籤", systemImage: "trash") }
        }
    }

    private func delete() { store.bookmarks.delete(bookmark.id) }

    private func icon(_ title: String, _ symbol: String) -> some View {
        Label(title, systemImage: symbol).labelStyle(.iconOnly).frame(width: 40, height: 44).contentShape(.rect)
    }

    private var pickButton: some View {
        Button { onPick(bookmark) } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline) {
                    Text(store.timeText(bookmark)).font(.body.monospacedDigit().weight(.medium))
                    Spacer()
                    Text(store.cameraText(bookmark)).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                }
                if !bookmark.note.isEmpty { Text(bookmark.note).font(.subheadline).foregroundStyle(.secondary).lineLimit(3) }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.borderless)   // 同一列還有別的按鈕時，各按各的
        .foregroundStyle(.primary)
        .accessibilityHint("跳到這個時間播放")
    }
}

extension View {
    /// 輸入書籤備註的小視窗
    func bookmarkNoteEditor(_ editing: Binding<Bookmark?>) -> some View { modifier(BookmarkNoteEditor(editing: editing)) }
}

private struct BookmarkNoteEditor: ViewModifier {
    @Binding var editing: Bookmark?
    @Environment(PhoneStore.self) private var store
    @State private var text = ""

    func body(content: Content) -> some View {
        content
            .onChange(of: editing) { _, b in if let b { text = b.note } }
            .alert("書籤備註", isPresented: Binding(get: { editing != nil }, set: { if !$0 { editing = nil } }), presenting: editing) { b in
                TextField("例如：有人按門鈴", text: $text)
                Button("取消", role: .cancel) {}
                Button("儲存") { store.bookmarks.setNote(b.id, text) }
            } message: { b in
                Text("\(store.timeText(b))・\(store.cameraText(b))")
            }
    }
}
