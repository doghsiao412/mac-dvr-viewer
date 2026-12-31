import SwiftUI

/// App 的分頁：攝影機（DVR 清單、即時、回放）、書籤、下載項目與設定
struct RootView: View {
    enum Page: Hashable { case cameras, bookmarks, downloads, settings }

    @Environment(DownloadLibrary.self) private var library
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.verticalSizeClass) private var vSize
    @State private var page = Page.cameras
    /// 攝影機分頁只顯示影像（全畫面、手機橫放）
    @State private var videoOnly = false
    /// 書籤分頁回放時只顯示影像
    @State private var bookmarkVideoOnly = false
    /// 結束全畫面後短暫縮 1 pt，讓左右分欄重新排版
    @State private var topInset: CGFloat = 0

    var body: some View {
        TabView(selection: $page) {
            Tab("攝影機", systemImage: "video", value: Page.cameras) {
                DeviceListView(videoOnly: $videoOnly)
                    .padding(.top, topInset)
                    .ignoresSafeArea()   // iPad：分頁會把左右分欄縮到狀態列下方
            }
            Tab("書籤", systemImage: "bookmark", value: Page.bookmarks) {
                BookmarksPage(videoOnly: $bookmarkVideoOnly)
            }
            Tab("下載項目", systemImage: "arrow.down.circle", value: Page.downloads) {
                NavigationStack { DownloadsView() }
            }
            .badge(library.pending.count)   // 下載中與排隊中的數量
            Tab("設定", systemImage: "gearshape", value: Page.settings) {
                PhoneSettingsView()
            }
        }
        // iPad：標籤列隱藏後再出現時，系統不會重排左右分欄，導覽列會和標籤列疊在同一排、返回鍵被蓋住
        .onChange(of: videoOnly) { _, on in
            guard !on else { return }
            Task {
                topInset = 1
                try? await Task.sleep(for: .milliseconds(100))
                topInset = 0
            }
        }
        .onChange(of: [hSize, vSize]) { _, _ in PhoneOrientation.foldChanged() }
        // 分欄裡的設定傳不到分頁外層
        .statusBarHidden(hidesChrome)
        .fullScreenSystemGestures(hidesChrome)
        .environment(\.showDownloads) { page = .downloads }
    }

    private var hidesChrome: Bool { (videoOnly && page == .cameras) || (bookmarkVideoOnly && page == .bookmarks) }
}

extension EnvironmentValues {
    /// 切到「下載項目」分頁
    @Entry var showDownloads: @MainActor () -> Void = {}
}
