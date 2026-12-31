import SwiftUI

/// 「書籤」分頁：所有 DVR、所有日期的書籤，點一下直接回放那個時間，按返回回到清單。
/// 有自己的導覽狀態，不影響「攝影機」分頁正在看的畫面
struct BookmarksPage: View {
    /// 由外層保存：分頁重建後停在同一個畫面
    @Bindable var nav: PhoneNav
    /// 回報給外層：目前只顯示影像
    @Binding var videoOnly: Bool

    @Environment(PhoneStore.self) private var store
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.verticalSizeClass) private var vSize
    @State private var editing: Bookmark?

    /// 全畫面，或手機橫放回放中：只留影像，收起分頁標籤
    private var onlyVideo: Bool { nav.fullScreen || (vSize == .compact && !nav.path.isEmpty) }

    var body: some View {
        let _ = nav.note(sizeClass: hSize)
        NavigationStack(path: $nav.path) {
            list.navigationDestination(for: PhoneRoute.self) { PhoneDestination(route: $0) }
        }
        .toolbarVisibility(onlyVideo ? .hidden : .automatic, for: .tabBar)
        .onChange(of: onlyVideo, initial: true) { _, on in videoOnly = on }
        .environment(\.phoneNav, nav)
        .onChange(of: nav.fullScreen) { _, on in if !on { PhoneOrientation.unlock() } }
        .onChange(of: store.devices.map(\.id)) { _, ids in
            // 正在回放的 DVR 被移除（可能是其他裝置移除的）
            if let c = nav.watching, !ids.contains(c.deviceID) { nav.path = [] }
        }
    }

    private var list: some View {
        let shown = store.visibleBookmarks()
        return List {
            ForEach(store.bookmarkDays(shown)) { day in
                Section(day.id) {
                    ForEach(day.items) { BookmarkRow(bookmark: $0, editing: $editing) { nav.path = [.bookmark($0)] } }
                }
            }
            if !shown.isEmpty {
                Section {} footer: { Text("共 \(shown.count) 個書籤。書籤只記時間，不會保存錄影；要留下影片請用「下載」。") }
            }
        }
        .listStyle(.insetGrouped)
        .overlay {
            if shown.isEmpty {
                ContentUnavailableView("還沒有書籤", systemImage: "bookmark",
                                       description: Text("回放時看到要記住的畫面，按書籤按鈕加入，就會列在這裡。"))
            }
        }
        .navigationTitle("書籤")
        .navigationBarTitleDisplayMode(.large)   // iPad 的分頁標籤會佔掉小標題的位置
        .bookmarkNoteEditor($editing)
    }
}
