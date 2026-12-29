import DVRKit
import SwiftUI

/// 可以縮放的影像（即時、回放、獨立攝影機視窗共用）
///
/// - 滾輪或觸控板、Magic Mouse 上下滑：以游標的位置為中心，往上放大、往下縮小
/// - 觸控板捏合：同樣以游標的位置為中心
/// - 放大後按住拖曳：移動畫面
/// - 左上角顯示倍率，點一下還原
struct ZoomableSurface: View {
    let renderer: VideoRenderer
    let aspect: VideoAspect
    @Binding var zoom: VideoZoom
    /// 倍率按鈕避開左上角其他東西（返回按鈕、全螢幕時浮出的標題列）
    var badgeInset = EdgeInsets()

    @State private var pinchStart: VideoZoom?
    @State private var dragStart: CGSize?
    @GestureState private var pinching = false
    @GestureState private var dragging = false

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            VideoSurface(renderer: renderer, aspect: aspect, zoom: zoom)
                .allowsHitTesting(false)
                .overlay { WheelCatcher { wheel(up: $0, precise: $1, at: $2, size) } }
                .contentShape(.rect)
                .gesture(magnify(size))
                // 放大後才能拖曳平移；沒放大時不要攔下拖曳
                .simultaneousGesture(drag(size), isEnabled: zoom.isZoomed)
                .pointerStyle(!zoom.isZoomed ? nil : dragging ? .grabActive : .grabIdle)
        }
        // 手勢結束或被系統中斷（這時不會呼叫 onEnded）
        .onChange(of: pinching) { _, on in if !on { pinchStart = nil } }
        .onChange(of: dragging) { _, on in if !on { dragStart = nil } }
        #if DEBUG
        .onChange(of: zoom) { _, z in UITestHarness.zoom = z; UITestHarness.zoomChanges += 1 }
        #endif
        .overlay(alignment: .topLeading) {
            if zoom.isZoomed {
                Button { withAnimation(.snappy) { zoom = VideoZoom() } } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.down.right.and.arrow.up.left")
                        Text(String(format: "%.1f×", zoom.scale)).monospacedDigit()
                    }
                    .font(.caption.weight(.semibold))
                    .fixedSize()
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                #if DEBUG
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { UITestHarness.badge = $0 }
                #endif
                .help("還原畫面大小")
                .accessibilityLabel("還原畫面大小")
                .accessibilityValue(String(format: "%.1f 倍", zoom.scale))
                .padding(6)
                .padding(badgeInset)
            }
        }
    }

    /// 沒放大時影像佔格子的寬、高比例（「符合畫面」時比例不同會留黑邊）
    private func content(_ size: CGSize) -> CGSize {
        guard aspect == .fit, let video = renderer.displaySize else { return CGSize(width: 1, height: 1) }
        return VideoZoom.fitted(video: video, in: size)
    }

    private func wheel(up: CGFloat, precise: Bool, at p: CGPoint, _ size: CGSize) {
        guard !dragging, !pinching else { return }
        let c = content(size)
        var z = zoom.clamped(content: c)
        z.zoom(to: z.scale * VideoZoom.wheelFactor(up: up, precise: precise), at: p, content: c)
        guard z != zoom else { return }
        // 一般滑鼠一格就是 1.2 倍，補一點過場才不會跳
        if precise { zoom = z } else { withAnimation(.easeOut(duration: 0.12)) { zoom = z } }
    }

    private func magnify(_ size: CGSize) -> some Gesture {
        MagnifyGesture()
            .updating($pinching) { _, on, _ in on = true }
            .onChanged { v in
                let c = content(size)
                let s = pinchStart ?? zoom.clamped(content: c)
                if pinchStart == nil { pinchStart = s }
                guard size.width > 0, size.height > 0 else { return }
                var z = s
                z.zoom(to: s.scale * v.magnification, at: CGPoint(x: v.startLocation.x / size.width, y: v.startLocation.y / size.height), content: c)
                zoom = z
            }
    }

    private func drag(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .updating($dragging) { _, on, _ in on = true }
            .onChanged { v in
                guard zoom.isZoomed, size.width > 0, size.height > 0 else { return }
                let c = content(size)
                let s = dragStart ?? zoom.clamped(content: c).pan
                if dragStart == nil { dragStart = s }
                zoom.move(to: CGSize(width: s.width + v.translation.width / size.width, height: s.height + v.translation.height / size.height), content: c)
            }
    }
}

extension NSEvent {
    /// 手指或滾輪往上的量（正值＝往上）。「自然捲動」只反轉內容移動的方向，縮放要看實際滾動的方向
    var scrollUp: CGFloat { isDirectionInvertedFromDevice ? -scrollingDeltaY : scrollingDeltaY }
}

/// 蓋在影像上接收滾輪的原生畫面；點擊、拖曳都讓給下面的 SwiftUI
private struct WheelCatcher: NSViewRepresentable {
    /// 往上的量、是否為精準捲動、游標位置（左上角 0,0、右下角 1,1）
    let onWheel: (CGFloat, Bool, CGPoint) -> Void

    func makeNSView(context: Context) -> WheelView { WheelView() }
    func updateNSView(_ v: WheelView, context: Context) { v.onWheel = onWheel }

    final class WheelView: NSView {
        var onWheel: (CGFloat, Bool, CGPoint) -> Void = { _, _, _ in }

        override var isFlipped: Bool { true }

        override func hitTest(_ point: NSPoint) -> NSView? {
            switch NSApp.currentEvent?.type {
            case .scrollWheel: super.hitTest(point)
            // 右鍵選單：SwiftUI 只問最上面這一層，回答 nil 就整個不會出現；接住後會自動往上交給 SwiftUI
            case .rightMouseDown: super.hitTest(point)
            case .leftMouseDown where NSApp.currentEvent?.modifierFlags.contains(.control) == true: super.hitTest(point)
            default: nil
            }
        }

        override func scrollWheel(with e: NSEvent) {
            // 手指離開後的慣性不算，否則輕輕一滑就衝到最大
            guard e.momentumPhase.isEmpty, e.scrollUp != 0, abs(e.scrollingDeltaY) > abs(e.scrollingDeltaX),
                  bounds.width > 0, bounds.height > 0 else { return }
            let p = convert(e.locationInWindow, from: nil)
            onWheel(e.scrollUp, e.hasPreciseScrollingDeltas, CGPoint(x: p.x / bounds.width, y: p.y / bounds.height))
        }
    }
}
