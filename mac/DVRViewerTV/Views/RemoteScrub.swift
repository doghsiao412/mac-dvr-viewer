import SwiftUI
import UIKit

/// 時間軸的遙控器操作：觸控板左右滑動、左右鍵。SwiftUI 在 tvOS 沒有拖曳手勢，所以用 UIKit 的手勢掛在視窗上，只在選到時間軸時啟用。
/// （不用 `onMoveCommand`：它分不出滑動和按鍵）
struct RemoteScrub: UIViewRepresentable {
    var enabled: Bool
    /// 要移動的秒數
    var onScrub: (TimeInterval) -> Void
    /// 手指正在滑動
    var onActive: (Bool) -> Void

    /// 每滑動一點要移動幾秒：慢慢滑可以微調，快速滑一次可以跳好幾個小時
    static func secondsPerPoint(speed: CGFloat) -> TimeInterval {
        0.5 + pow(min(Double(abs(speed)), 4000) / 3000, 1.5) * 40
    }

    /// 按一下 1 分鐘，按住越久跳越多
    static func step(repeats: Int) -> TimeInterval { repeats < 10 ? 60 : repeats < 30 ? 300 : 900 }

    func makeUIView(context: Context) -> Probe { Probe() }

    func updateUIView(_ v: Probe, context: Context) {
        v.onScrub = onScrub
        v.onActive = onActive
        v.setEnabled(enabled)
    }

    static func dismantleUIView(_ v: Probe, coordinator: ()) { v.remove() }

    final class Probe: UIView, UIGestureRecognizerDelegate {
        var onScrub: ((TimeInterval) -> Void)?
        var onActive: ((Bool) -> Void)?
        private var recognizers: [UIGestureRecognizer] = []
        private var on = false
        private var lastX: CGFloat = 0
        private var repeater: Task<Void, Never>?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            remove()
            guard let window else { return }
            let pan = UIPanGestureRecognizer(target: self, action: #selector(panned))
            pan.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.indirect.rawValue)]
            pan.allowedPressTypes = []
            recognizers = [pan] + [UIPress.PressType.leftArrow, .rightArrow].map { type in
                let press = UILongPressGestureRecognizer(target: self, action: type == .leftArrow ? #selector(left) : #selector(right))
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

        /// 上下滑動是要移到別的按鈕，不處理
        override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let pan = g as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y)
        }

        @objc private func panned(_ g: UIPanGestureRecognizer) {
            let x = g.translation(in: g.view).x
            switch g.state {
            case .began:
                lastX = x
                onActive?(true)
            case .changed:
                let dx = x - lastX
                lastX = x
                if dx != 0 { onScrub?(Double(dx) * RemoteScrub.secondsPerPoint(speed: g.velocity(in: g.view).x)) }
            case .ended, .cancelled, .failed: onActive?(false)
            default: break
            }
        }

        @objc private func left(_ g: UIGestureRecognizer) { pressed(g, -1) }
        @objc private func right(_ g: UIGestureRecognizer) { pressed(g, 1) }

        private func pressed(_ g: UIGestureRecognizer, _ sign: Double) {
            switch g.state {
            case .began:
                repeater?.cancel()
                onScrub?(sign * RemoteScrub.step(repeats: 0))
                repeater = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(450))
                    var n = 1
                    while !Task.isCancelled {
                        self?.onScrub?(sign * RemoteScrub.step(repeats: n))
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
