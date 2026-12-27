import SwiftUI

/// 調整位置時輕微晃動，像 iPhone 主畫面。開啟「減少動態效果」時改用外框表示
struct Jiggle: ViewModifier {
    let on: Bool
    let width: CGFloat
    let seed: Double
    var cornerRadius: CGFloat = 8
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !on || reduceMotion)) { t in
            // 格子越寬角度越小，邊緣晃動的幅度才會一致；各格錯開，不要整齊劃一
            let angle = on && !reduceMotion ? sin(t.date.timeIntervalSinceReferenceDate * 20 + seed * 2) * min(1.2, 180 / max(width, 1)) : 0
            content.rotationEffect(.degrees(angle))
        }
        .overlay {
            if on, reduceMotion { RoundedRectangle(cornerRadius: cornerRadius).strokeBorder(Color.accentColor, lineWidth: 2).allowsHitTesting(false) }
        }
    }
}
