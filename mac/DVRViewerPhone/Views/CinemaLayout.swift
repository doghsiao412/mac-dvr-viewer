import SwiftUI

/// 手機橫放的滿版影像：影像用滿整個高度，按鈕放在影像左右兩側的黑邊，不蓋住畫面。
///
/// 一般 iPhone 橫放時 16:9 的影像左右各剩約 80 pt。瀏海（動態島）在其中一側的正中間，
/// 所以每側只用上、下兩個角落（各最多兩顆 44 pt 按鈕）。
/// 沒有足夠黑邊的螢幕（例如 iPhone Duo 外螢幕、比例 16:9 的機型）：按鈕疊在影像邊緣並避開鏡頭（安全區域），由外層幾秒後收起。
struct CinemaLayout<Video: View, LeadingTop: View, LeadingBottom: View, TrailingTop: View, TrailingBottom: View, Bar: View>: View {
    /// 顯示兩側的按鈕
    let showButtons: Bool
    /// 顯示影像底部的控制列（時間軸）
    let showBar: Bool
    /// 影像上方的小標題（攝影機名稱、日期）：出現幾秒後淡出，不一直蓋在影像上；點一下畫面或換攝影機時再出現
    var title: String?
    /// 兩側有沒有足夠的黑邊放按鈕（由版面量出後回報）
    @Binding var sideSpace: Bool
    let onTap: () -> Void
    /// 參數：兩側欄寬（影像上的東西要避開這個寬度）
    @ViewBuilder let video: (CGFloat) -> Video
    @ViewBuilder let leadingTop: LeadingTop
    @ViewBuilder let leadingBottom: LeadingBottom
    @ViewBuilder let trailingTop: TrailingTop
    @ViewBuilder let trailingBottom: TrailingBottom
    @ViewBuilder let bar: Bar

    @State private var titleVisible = true

    static func sideGap(_ s: CGSize) -> CGFloat { max((s.width - s.height * 16 / 9) / 2, 0) }
    private static var minColumn: CGFloat { 60 }

    var body: some View {
        GeometryReader { safe in
            let insets = safe.safeAreaInsets
            content(insets).ignoresSafeArea()
        }
        .toolbarVisibility(.hidden, for: .navigationBar)
        .statusBarHidden()
        .persistentSystemOverlays(.hidden)
    }

    private func content(_ insets: EdgeInsets) -> some View {
        GeometryReader { geo in
            let gap = Self.sideGap(geo.size)
            let roomy = gap >= Self.minColumn
            let edge = roomy ? EdgeInsets() : insets
            let left = roomy ? gap : Self.minColumn + edge.leading
            let right = roomy ? gap : Self.minColumn + edge.trailing
            ZStack {
                Color.black
                video(left)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .contentShape(.rect)
                    .onTapGesture(perform: onTap)

                if showButtons, titleVisible, let title {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .videoLabelStyle()
                        .frame(maxHeight: .infinity, alignment: .top)
                        .padding(.top, 10)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
                if showBar {
                    bar
                        .foregroundStyle(.white)
                        .padding(.top, 26)
                        .padding(.bottom, max(10, edge.bottom))
                        .padding(.horizontal, 8)
                        .frame(width: max(geo.size.width - left - right, 0))
                        // 內容層的漸層底：不用整片玻璃，影像仍看得到
                        .background(LinearGradient(colors: [.clear, .black.opacity(0.6), .black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
                        .offset(x: (left - right) / 2)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
                if showButtons {
                    GlassEffectContainer(spacing: 4) {
                        HStack(spacing: 0) {
                            side(left, edge, leading: true) { leadingTop } bottom: { leadingBottom }
                            Spacer(minLength: 0)
                            side(right, edge, leading: false) { trailingTop } bottom: { trailingBottom }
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
        .padding(.top, max(14, edge.top))
        .padding(.bottom, max(14, edge.bottom))
        .padding(leading ? .leading : .trailing, leading ? edge.leading : edge.trailing)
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
