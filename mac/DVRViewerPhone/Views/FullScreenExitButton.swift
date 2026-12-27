import SwiftUI

/// 分割畫面的「結束全畫面」按鈕（單一攝影機的全畫面用 `CinemaLayout`）。
/// iPhone Duo 展開：右上角；iPad：左上角。位置與外觀和 `CinemaLayout` 相同。
/// iPhone Duo 外螢幕：狀態列與導覽按鈕在畫面右側那一欄（右側安全區域），按鈕放進去，不蓋住影像；沒有這一欄時放在右上角。
struct FullScreenExitButton: ViewModifier {
    let visible: Bool
    /// 調整順序時同一個位置改成「完成」，按了仍留在全畫面
    let onDone: (() -> Void)?
    let action: () -> Void
    @State private var insets = EdgeInsets()
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.verticalSizeClass) private var vSize
    private var large: Bool { hSize == .regular && vSize != .compact }
    private var isPhone: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    /// 右側欄寬度至少這麼多才放進去（一般 iPhone 橫放的右側安全區域只有瀏海那一點）
    private static let columnWidth: CGFloat = 60

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { insets = $0 }
            .overlay(alignment: large && !isPhone ? .topLeading : .topTrailing) {
                if visible {
                    if let onDone {
                        doneButton(onDone)
                    } else if large {
                        Button(action: action) {
                            CinemaButtonLabel(title: "結束全畫面", systemImage: "arrow.down.right.and.arrow.up.left")
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(.cancelAction)
                        .environment(\.colorScheme, .dark)
                        .padding(isPhone ? .trailing : .leading, 20)
                        .padding(.top, max(14 - insets.top, 0))
                        .offset(x: isPhone ? insets.trailing : 0)   // 右側安全區域是空的狀態列欄
                    } else if insets.trailing >= Self.columnWidth {
                        // 右側欄。直放：鏡頭在右上角，放在鏡頭與狀態列（時間、訊號）下方；橫放：鏡頭在右下角，靠上
                        button
                            .frame(width: insets.trailing)
                            .padding(.top, vSize == .compact ? max(14 - insets.top, 0) : 180 - insets.top)
                            .offset(x: insets.trailing)
                    } else {
                        button.padding(8)
                    }
                }
            }
    }

    @ViewBuilder private func doneButton(_ onDone: @escaping () -> Void) -> some View {
        let button = Button("完成", action: onDone)
            .font(.body.weight(.semibold))
            .buttonStyle(.glassProminent)
            .buttonBorderShape(.capsule)
            .fixedSize()
            .keyboardShortcut(.cancelAction)
        if large {
            button.controlSize(.large)
                .padding(isPhone ? .trailing : .leading, 20)
                .padding(.top, max(14 - insets.top, 0))
                .offset(x: isPhone ? insets.trailing : 0)
        } else if insets.trailing >= Self.columnWidth {
            button.controlSize(.small)
                .frame(width: insets.trailing)
                .padding(.top, vSize == .compact ? max(14 - insets.top, 0) : 180 - insets.top)
                .offset(x: insets.trailing)
        } else {
            button.padding(8)
        }
    }

    private var button: some View {
        Button(action: action) {
            Label("結束全畫面", systemImage: "arrow.down.right.and.arrow.up.left")
                .labelStyle(.iconOnly)
                .font(.title3)
                .frame(width: 32, height: 32)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .keyboardShortcut(.cancelAction)   // 接鍵盤時按 Esc 結束
    }
}

extension View {
    /// 全畫面看影像時的系統手勢。iPhone：鎖住底部橫條（變淡），第一次滑只喚醒它，第二次才回主畫面或切換 App，
    /// 免得操作時間軸時誤觸。橫條設成自動隱藏時這個鎖會失效，所以兩者只能擇一。
    /// iPad 螢幕大、不容易誤觸，維持隱藏橫條。
    @ViewBuilder func fullScreenSystemGestures(_ on: Bool = true) -> some View {
        if UIDevice.current.userInterfaceIdiom == .phone {
            defersSystemGestures(on: on ? .bottom : [])
        } else {
            persistentSystemOverlays(on ? .hidden : .automatic)
        }
    }

    func fullScreenExitButton(visible: Bool, onDone: (() -> Void)? = nil, action: @escaping () -> Void) -> some View {
        modifier(FullScreenExitButton(visible: visible, onDone: onDone, action: action))
    }
}
