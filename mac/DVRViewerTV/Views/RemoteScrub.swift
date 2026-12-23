import SwiftUI
import UIKit

/// 時間軸的遙控器操作：左右選時間、上下調整範圍，滑動觸控板或按方向鍵都可以。
/// SwiftUI 在 tvOS 沒有拖曳手勢，所以用 UIKit 的手勢掛在視窗上，只在選到時間軸時啟用。
/// （不用 `onMoveCommand`：它分不出滑動和按鍵）
struct RemoteScrub: UIViewRepresentable {
    var enabled: Bool
    /// 時間軸目前顯示幾秒：範圍越小，左右移動越細
    var span: TimeInterval
    /// 要移動的秒數
    var onScrub: (TimeInterval) -> Void
    /// 放大倍數要乘上多少：大於 1 是放大
    var onZoom: (Double) -> Void
    /// 手指正在滑動
    var onActive: (Bool) -> Void

    static let day: TimeInterval = 86400

    /// 每滑動一點要移動幾秒：慢慢滑可以微調，快速滑一次可以跳過大半個範圍
    static func secondsPerPoint(speed: CGFloat, span: TimeInterval) -> TimeInterval {
        min(0.5, span / 3600) + pow(min(Double(abs(speed)), 4000) / 3000, 1.5) * 40 * span / day
    }

    /// 按一下左右鍵移動多少，按住越久跳越多
    static func step(repeats: Int, span: TimeInterval) -> TimeInterval {
        (span > 7200 ? 60 : span > 1200 ? 10 : 1) * (repeats < 10 ? 1 : repeats < 30 ? 5 : 15)
    }

    func makeUIView(context: Context) -> Probe { Probe() }

    func updateUIView(_ v: Probe, context: Context) {
        v.span = span
        v.onScrub = onScrub
        v.onZoom = onZoom
        v.onActive = onActive
        v.setEnabled(enabled)
    }

    static func dismantleUIView(_ v: Probe, coordinator: ()) { v.remove() }

    final class Probe: UIView, UIGestureRecognizerDelegate {
        var span = RemoteScrub.day
        var onScrub: ((TimeInterval) -> Void)?
        var onZoom: ((Double) -> Void)?
        var onActive: ((Bool) -> Void)?
        private var recognizers: [UIGestureRecognizer] = []
        private var on = false
        private var last = CGPoint.zero
        /// 這次滑動是左右還是上下：開始時決定，中途不換
        private var horizontal = true
        private var repeater: Task<Void, Never>?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            remove()
            guard let window else { return }
            let pan = UIPanGestureRecognizer(target: self, action: #selector(panned))
            pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
            pan.allowedPressTypes = []
            let keys: [(UIPress.PressType, Selector)] = [(.leftArrow, #selector(left)), (.rightArrow, #selector(right)),
                                                         (.upArrow, #selector(up)), (.downArrow, #selector(down))]
            recognizers = [pan] + keys.map { type, action in
                let press = UILongPressGestureRecognizer(target: self, action: action)
                press.minimumPressDuration = 0
                press.allowedPressTypes = [NSNumber(value: type.rawValue)]
                press.allowedTouchTypes = []
                return press
            }
            for r in recognizers {
                r.delegate = self
                r.cancelsTouchesInView = false
                r.isEnabled = on
                window.addGestureRecognizer(r)
            }
        }

        func setEnabled(_ value: Bool) {
            guard value != on else { return }
            on = value
            recognizers.forEach { $0.isEnabled = value }
            if !value { repeater?.cancel() }
        }

        func remove() {
            repeater?.cancel()
            recognizers.forEach { $0.view?.removeGestureRecognizer($0) }
            recognizers = []
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            horizontal = abs(v.x) > abs(v.y)
            // 已經顯示整天還往下滑：是要移到下面的按鈕，不處理
            return horizontal || v.y < 0 || span < RemoteScrub.day
        }

        @objc private func panned(_ g: UIPanGestureRecognizer) {
            let p = g.translation(in: g.view)
            switch g.state {
            case .began:
                last = p
                onActive?(true)
            case .changed:
                let dx = p.x - last.x, dy = p.y - last.y
                last = p
                if horizontal, dx != 0 {
                    onScrub?(Double(dx) * RemoteScrub.secondsPerPoint(speed: g.velocity(in: g.view).x, span: span))
                } else if !horizontal, dy != 0 {
                    onZoom?(exp(-Double(dy) / 300))
                }
            case .ended, .cancelled, .failed: onActive?(false)
            default: break
            }
        }

        @objc private func left(_ g: UIGestureRecognizer) { pressed(g) { $0.onScrub?(-RemoteScrub.step(repeats: $1, span: $0.span)) } }
        @objc private func right(_ g: UIGestureRecognizer) { pressed(g) { $0.onScrub?(RemoteScrub.step(repeats: $1, span: $0.span)) } }
        @objc private func up(_ g: UIGestureRecognizer) { pressed(g) { $0.onZoom?($1 == 0 ? 2 : 1.2) } }
        @objc private func down(_ g: UIGestureRecognizer) { pressed(g) { $0.onZoom?($1 == 0 ? 0.5 : 1 / 1.2) } }

        /// 按下時動作一次，按住就重複；參數是第幾次重複
        private func pressed(_ g: UIGestureRecognizer, _ action: @escaping (Probe, Int) -> Void) {
            switch g.state {
            case .began:
                repeater?.cancel()
                action(self, 0)
                repeater = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(450))
                    var n = 1
                    while !Task.isCancelled, let self {
                        action(self, n)
                        n += 1
                        try? await Task.sleep(for: .milliseconds(120))
                    }
                }
            case .ended, .cancelled, .failed: repeater?.cancel()
            default: break
            }
        }
    }
}
