import SwiftUI

/// 手機橫放的滿版影像：影像用滿整個高度，按鈕放在影像左右兩側的黑邊，不蓋住畫面。
///
/// 一般 iPhone 橫放時 16:9 的影像左右各剩約 80 pt。瀏海（動態島）在其中一側的正中間，
/// 所以每側只用上、下兩個角落（各最多兩顆 44 pt 按鈕）。
/// 兩側沒有足夠黑邊的螢幕（例如 iPhone Duo）：按鈕疊在影像邊緣並避開鏡頭，由外層幾秒後收起；上下有黑邊時控制列放在影像下方，一直顯示。
/// iPhone Duo（外螢幕與展開）：按鈕全部排在右側一欄，與系統的按鈕欄一致。
struct CinemaLayout<Video: View, LeadingTop: View, Extra: View, LeadingBottom: View, TrailingTop: View, TrailingBottom: View, Bar: View>: View {
    /// 顯示兩側的按鈕
    let showButtons: Bool
    /// 顯示影像底部的控制列（時間軸）
    let showBar: Bool
    /// 控制列比平常多出的高度（標示段落那一列）
    var barExtra: CGFloat = 0
    /// 影像上方的小標題（攝影機名稱、日期）：出現幾秒後淡出，不一直蓋在影像上；點一下畫面或換攝影機時再出現
    var title: String?
    /// 兩側有沒有足夠的黑邊放按鈕（由版面量出後回報）
    @Binding var sideSpace: Bool
    let onTap: () -> Void
    /// 參數：兩側欄寬（影像上的東西要避開這個寬度）
    @ViewBuilder let video: (CGFloat) -> Video
    @ViewBuilder let leadingTop: LeadingTop
    /// 第三組按鈕（回放的日期）：一般 iPhone 每個角落最多兩顆，放在左下；控制列在影像下方時（iPhone Duo、iPad）接在上方按鈕之後，不佔時間軸的寬度
    @ViewBuilder let extra: Extra
    @ViewBuilder let leadingBottom: LeadingBottom
    @ViewBuilder let trailingTop: TrailingTop
    @ViewBuilder let trailingBottom: TrailingBottom
    @ViewBuilder let bar: Bar

    @State private var titleVisible = true
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.verticalSizeClass) private var vSize
    /// 寬高都充裕的螢幕（iPhone Duo 展開、iPad）：右側安全區域是狀態列與導覽按鈕的欄，全畫面時是空的，
    /// 不必避開；左右用相同的欄寬，影像與控制列才會置中
    private var large: Bool { hSize == .regular && vSize != .compact }
    /// 欄寬 84：按鈕中心與下方控制列兩端的按鈕（內縮 20＋半徑 22）對齊
    private static var largeColumn: CGFloat { 84 }

    static func sideGap(_ s: CGSize) -> CGFloat { max((s.width - s.height * 16 / 9) / 2, 0) }
    private static var minColumn: CGFloat { 60 }
    /// iPhone Duo 外螢幕橫放時，鏡頭所在那一側的安全區域是一整欄，但只有一個角落真的被鏡頭佔用
    private static func hasCamera(_ inset: CGFloat) -> Bool { inset >= minColumn }
    private static var cameraHeight: CGFloat { 78 }
    /// 按鈕欄寬：鏡頭欄本身就放得下按鈕，不再往影像裡推
    private static func column(_ inset: CGFloat) -> CGFloat { hasCamera(inset) ? inset : minColumn + inset }

    var body: some View {
        GeometryReader { safe in
            let insets = safe.safeAreaInsets
            content(insets).ignoresSafeArea()
        }
        .toolbarVisibility(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden()   // 見 `PlaybackView` 的 toolbar：不留按鈕給系統殘留在影像上
        .statusBarHidden()
        .fullScreenSystemGestures()
    }

    private func content(_ insets: EdgeInsets) -> some View {
        GeometryReader { geo in
            let gap = Self.sideGap(geo.size)
            let roomy = gap >= Self.minColumn
            // 一般 iPhone：左右已有黑邊，只有底部要讓出 Home 橫條，操作時間軸才不會滑到它
            let edge = roomy ? EdgeInsets(top: 0, leading: 0, bottom: 22, trailing: 0)
                : large ? EdgeInsets(top: insets.top, leading: 0, bottom: insets.bottom, trailing: 0) : insets
            // iPhone Duo：畫面比 16:9 高，黑邊在上下
            let oneSide = !roomy && UIDevice.current.userInterfaceIdiom == .phone && geo.size.height > geo.size.width * 9 / 16 + 1
            let left = roomy ? gap : large ? Self.largeColumn : Self.column(edge.leading)
            let right = roomy ? gap : large || (oneSide && !Self.hasCamera(edge.trailing)) ? Self.largeColumn : Self.column(edge.trailing)
            // 黑邊在上下（iPhone Duo）：影像靠上，控制列整排放在影像下方，不蓋住畫面與錄影上的時間
            // （底部只要避開 Home 橫條，不必留滿安全區域的高度）
            let floor = min(max(10, edge.bottom), 22)
            let base = 52 + floor
            let below = !roomy && Bar.self != EmptyView.self && geo.size.height - geo.size.width * 9 / 16 >= base
            let videoHeight = below ? max(geo.size.height - base - barExtra, 0) : geo.size.height
            ZStack(alignment: .top) {
                Color.black
                video(left)
                    .frame(width: geo.size.width, height: videoHeight)
                    .contentShape(.rect)
                    .onTapGesture(perform: onTap)

                if showButtons, titleVisible, let title {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .videoLabelStyle()
                        .padding(.top, 10)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
                if below {
                    HStack(alignment: .bottom, spacing: 8) {
                        leadingBottom
                        bar
                        trailingBottom
                    }
                    .foregroundStyle(.white)
                    .padding(.leading, 20)
                    .padding(.trailing, Self.hasCamera(edge.trailing) ? edge.trailing : 20)   // 鏡頭在右下角時避開
                    .padding(.bottom, floor)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                } else if showBar {
                    bar
                        .foregroundStyle(.white)
                        .padding(.top, 26)
                        .padding(.bottom, max(10, edge.bottom))
                        .padding(.leading, left + 8)
                        .padding(.trailing, right + 8)
                        // 內容層的漸層底：不用整片玻璃，影像仍看得到
                        .background(LinearGradient(colors: [.clear, .black.opacity(0.6), .black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if showButtons {
                    GlassEffectContainer(spacing: 4) {
                        HStack(spacing: 0) {
                            if !oneSide { side(left, edge, leading: true) {
                                leadingTop
                                if below { extra }
                            } bottom: {
                                if !below { extra; leadingBottom }
                            } }
                            Spacer(minLength: 0)
                            side(right, edge, leading: false) {
                                if oneSide { leadingTop; extra }
                                trailingTop
                            } bottom: {
                                if !below {
                                    if oneSide { leadingBottom }
                                    trailingBottom
                                }
                            }
                        }
                    }
                    .transition(.opacity)
                }
            }
            .environment(\.colorScheme, .dark)
            .onChange(of: roomy, initial: true) { _, r in sideSpace = r }
        }
        .task(id: TitleKey(title: title, buttons: showButtons, bar: showBar)) {
            guard showButtons else { return }
            // 時間軸收起的當下不要再把標題叫出來
            if !showBar && Bar.self != EmptyView.self { withAnimation(.easeOut) { titleVisible = false }; return }
            withAnimation(.easeOut) { titleVisible = true }
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut) { titleVisible = false }
        }
    }

    private struct TitleKey: Hashable {
        let title: String?
        let buttons, bar: Bool
    }

    private func side<A: View, B: View>(_ width: CGFloat, _ edge: EdgeInsets, leading: Bool, @ViewBuilder top: () -> A, @ViewBuilder bottom: () -> B) -> some View {
        VStack(spacing: 8) {
            top()
            Spacer(minLength: 0)
            bottom()
        }
        // 鏡頭欄：鏡頭在左邊時位於上方、在右邊時位於下方，按鈕排在同一欄並避開它
        .padding(.top, leading && Self.hasCamera(edge.leading) ? Self.cameraHeight : max(14, edge.top))
        .padding(.bottom, !leading && Self.hasCamera(edge.trailing) ? Self.cameraHeight : max(14, edge.bottom))
        .frame(width: width)
    }
}

/// 滿版影像兩側的圓形按鈕外觀（44 pt）
struct CinemaButtonLabel: View {
    let title: String
    let systemImage: String

    var body: some View {
        Label(title, systemImage: systemImage)
            .labelStyle(.iconOnly)
            .font(.body.weight(.semibold))
            .foregroundStyle(.white)
            .cinemaButton()
    }
}

extension View {
    func cinemaButton() -> some View {
        self
            .frame(width: 44, height: 44)
            .contentShape(.circle)
            .glassEffect(.regular.interactive(), in: .circle)
    }
}
