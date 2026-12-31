import SwiftUI

/// App 的分頁：攝影機（DVR 清單、即時、回放）、書籤、下載項目與設定
struct RootView: View {
    enum Page: Hashable { case cameras, bookmarks, downloads, settings }

    @Environment(DownloadLibrary.self) private var library
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.verticalSizeClass) private var vSize
    @State private var page = Page.cameras
    // 兩個分頁的導覽狀態放在最外層：分頁重建後停在同一個畫面
    @State private var cameraNav = PhoneNav()
    @State private var bookmarkNav = PhoneNav()
    /// 換號碼就重建整個分頁介面（見 `rebuildTabsAfterFolding`）
    @State private var tabsID = 0
    @State private var needsRebuild = false
    /// 攝影機分頁只顯示影像（全畫面、手機橫放）
    @State private var videoOnly = false
    /// 書籤分頁回放時只顯示影像
    @State private var bookmarkVideoOnly = false
    /// 結束全畫面後短暫縮 1 pt，讓左右分欄重新排版
    @State private var topInset: CGFloat = 0

    var body: some View {
        TabView(selection: $page) {
            Tab("攝影機", systemImage: "video", value: Page.cameras) {
                DeviceListView(nav: cameraNav, videoOnly: $videoOnly)
                    .padding(.top, topInset)
                    .ignoresSafeArea()   // iPad：分頁會把左右分欄縮到狀態列下方
            }
            Tab("書籤", systemImage: "bookmark", value: Page.bookmarks) {
                BookmarksPage(nav: bookmarkNav, videoOnly: $bookmarkVideoOnly)
            }
            Tab("下載項目", systemImage: "arrow.down.circle", value: Page.downloads) {
                NavigationStack { DownloadsView() }
            }
            .badge(library.pending.count)   // 下載中與排隊中的數量
            Tab("設定", systemImage: "gearshape", value: Page.settings) {
                PhoneSettingsView()
            }
        }
        .id(tabsID)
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
        .onChange(of: hSize) { old, new in if old == .regular, new == .compact { rebuildTabsAfterFolding() } }
        .onChange(of: page) { rebuildTabsIfNeeded() }
        // 分欄裡的設定傳不到分頁外層
        .statusBarHidden(hidesChrome)
        .fullScreenSystemGestures(hidesChrome)
        .environment(\.showDownloads) { page = .downloads }
    }

    /// iPhone Duo 會把導覽列的按鈕併進分頁標籤那一欄。展開再摺回之後，系統的分頁控制器有時不再更新那一欄：
    /// 手機轉橫、按鈕都收起來了，返回鍵和空按鈕還留在影像上，之後每次轉橫都一樣。
    /// 只換掉裡面的頁面、收放標籤列都沒有用，要換一個新的分頁控制器
    private func rebuildTabsAfterFolding() {
        guard PhoneOrientation.hasVerticalBar else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(600))   // 等摺疊的轉場與路徑重排結束
            needsRebuild = true
            // 開著面板時先等它關掉，免得面板被收掉
            while needsRebuild, hSize == .compact, PhoneOrientation.isPresenting { try? await Task.sleep(for: .milliseconds(500)) }
            rebuildTabsIfNeeded()
        }
    }

    /// 只有攝影機、書籤會看影像：在下載項目、設定時先不動，免得勾選到一半或子頁面被重設，換到前兩頁再重建
    private func rebuildTabsIfNeeded() {
        guard needsRebuild, hSize == .compact, page == .cameras || page == .bookmarks, !PhoneOrientation.isPresenting else { return }
        needsRebuild = false
        cameraNav.willRebuild()
        bookmarkNav.willRebuild()
        tabsID += 1
    }

    private var hidesChrome: Bool { (videoOnly && page == .cameras) || (bookmarkVideoOnly && page == .bookmarks) }
}

extension EnvironmentValues {
    /// 切到「下載項目」分頁
    @Entry var showDownloads: @MainActor () -> Void = {}
}
