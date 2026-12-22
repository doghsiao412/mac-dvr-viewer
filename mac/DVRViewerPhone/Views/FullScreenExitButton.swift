import SwiftUI

/// 全畫面的「結束全畫面」按鈕。
/// iPhone Duo 的狀態列與導覽按鈕在畫面右側那一欄（右側安全區域）：有這一欄時按鈕放進去，
/// 位置與平常導覽列的返回鍵相同，不蓋住影像；沒有這一欄時放在右上角。
struct FullScreenExitButton: ViewModifier {
    let visible: Bool
    let action: () -> Void
    @State private var insets = EdgeInsets()

    /// 右側欄寬度至少這麼多才放進去（一般 iPhone 橫放的右側安全區域只有瀏海那一點）
    private static let columnWidth: CGFloat = 60

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: EdgeInsets.self) { $0.safeAreaInsets } action: { insets = $0 }
            .overlay(alignment: .topTrailing) {
                if visible {
                    if insets.trailing >= Self.columnWidth {
                        // 右側欄：狀態列（時間、訊號）下方
                        button
                            .frame(width: insets.trailing)
                            .padding(.top, 180 - insets.top)
                            .offset(x: insets.trailing)
                    } else {
                        button.padding(8)
                    }
                }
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

    func fullScreenExitButton(visible: Bool, action: @escaping () -> Void) -> some View {
        modifier(FullScreenExitButton(visible: visible, action: action))
    }
}
