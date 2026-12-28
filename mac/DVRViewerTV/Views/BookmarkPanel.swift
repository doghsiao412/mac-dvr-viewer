import SwiftUI

/// 回看的書籤：在目前時間加入，或選一個跳過去。備註在 iPhone、iPad 或 Mac 上輸入，這裡只顯示
struct BookmarkPanel: View {
    /// 目前的時間（顯示在「加入書籤」旁）
    let timeText: String
    var onAdd: () -> Void
    var onSelect: (Bookmark) -> Void
    var onInput: () -> Void

    private enum Item: Hashable { case add, mark(UUID) }

    @Environment(TVStore.self) private var store
    @FocusState private var focus: Item?

    var body: some View {
        let shown = store.visibleBookmarks()
        VStack(alignment: .leading, spacing: 20) {
            Text(shown.isEmpty ? "書籤" : "書籤（\(shown.count)）").font(.system(size: 40, weight: .semibold))
            Button(action: onAdd) {
                HStack {
                    Label("加入書籤", systemImage: "plus")
                    Spacer()
                    Text(timeText).monospacedDigit()
                }
                .font(.system(size: 30, weight: .medium))
                .padding(.horizontal, 28).frame(height: 78)
            }
            .buttonStyle(RowStyle())
            .focusEffectDisabled()
            .focused($focus, equals: .add)
            if shown.isEmpty {
                Text("還沒有書籤。書籤只記時間，不會保存錄影；開啟 iCloud 同步後，在 iPhone、iPad 或 Mac 加的書籤也會出現在這裡。")
                    .font(.system(size: 26)).foregroundStyle(.secondary)
                    .frame(maxHeight: .infinity, alignment: .top)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(store.bookmarkDays(shown)) { day in
                            Text(day.id).font(.system(size: 24)).foregroundStyle(.secondary).padding(.top, 12)
                            ForEach(day.items) { row($0) }
                        }
                    }
                    .padding(.horizontal, 12).padding(.bottom, 12)   // 選取時會放大，不要被切掉
                }
                .padding(.horizontal, -12)
                Text("按住可以刪除書籤。按返回鍵關閉").font(.system(size: 24)).foregroundStyle(.secondary)
            }
        }
        .padding(48)
        .frame(width: 960, height: 860)
        .background(Color(white: 0.11).opacity(0.97), in: .rect(cornerRadius: 40))
        .foregroundStyle(.white)
        .focusSection()
        .onAppear { Task { focus = .add } }
        .onChange(of: focus) { _, _ in onInput() }
    }

    private func row(_ b: Bookmark) -> some View {
        Button { onSelect(b) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(store.timeText(b)).monospacedDigit().fontWeight(.medium)
                    Spacer()
                    Text(store.cameraText(b)).lineLimit(1).opacity(0.7)
                }
                .font(.system(size: 30))
                if !b.note.isEmpty { Text(b.note).font(.system(size: 26)).lineLimit(2).opacity(0.8) }
            }
            .padding(.horizontal, 28).padding(.vertical, 16)
        }
        .buttonStyle(RowStyle())
        .focusEffectDisabled()
        .focused($focus, equals: .mark(b.id))
        .contextMenu {
            Button("刪除書籤", systemImage: "trash", role: .destructive) { onInput(); store.bookmarks.delete(b.id) }
        }
    }

    private struct RowStyle: ButtonStyle {
        @Environment(\.isFocused) private var focused

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(focused ? .black : .white)
                .background(focused ? Color.white : Color.white.opacity(0.12), in: .rect(cornerRadius: 18))
                .scaleEffect(configuration.isPressed ? 0.98 : focused ? 1.02 : 1)
                .animation(.easeOut(duration: 0.12), value: focused)
        }
    }
}
