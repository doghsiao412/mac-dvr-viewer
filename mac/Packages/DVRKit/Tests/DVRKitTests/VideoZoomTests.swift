import CoreGraphics
import Testing
@testable import DVRKit

struct VideoZoomTests {
    /// 畫面上的一點，對應到影像的哪裡（0…1）
    private func content(_ z: VideoZoom, _ p: CGPoint) -> CGPoint {
        CGPoint(x: (p.x - 0.5 - z.pan.width) / z.scale + 0.5, y: (p.y - 0.5 - z.pan.height) / z.scale + 0.5)
    }

    @Test(arguments: [CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.1, y: 0.9), CGPoint(x: 1, y: 0)])
    func zoomingInKeepsPointUnderCursor(_ p: CGPoint) {
        var z = VideoZoom()
        for _ in 0..<8 { z.zoom(to: z.scale * 1.2, at: p) }
        let c = content(z, p)
        #expect(z.scale > 4)
        #expect(abs(c.x - p.x) < 0.0001 && abs(c.y - p.y) < 0.0001)
    }

    /// 拖到角落再從別的位置縮小：影像一直蓋滿畫面，不露出黑邊；回到 1 倍時回正
    @Test func neverShowsEdges() {
        var z = VideoZoom()
        z.zoom(to: 6, at: CGPoint(x: 0, y: 0))
        z.move(to: CGSize(width: -99, height: 99))
        while z != VideoZoom() {
            let a = content(z, .zero), b = content(z, CGPoint(x: 1, y: 1))
            #expect(a.x > -0.0001 && a.y > -0.0001 && b.x < 1.0001 && b.y < 1.0001)
            z.zoom(to: z.scale / 1.2, at: CGPoint(x: 0.9, y: 0.2))
        }
    }

    /// 影像比格子扁（上下有黑邊）：拖到底也不會停在黑邊；還沒蓋滿高度時上下置中
    @Test func letterboxStaysOut() {
        let c = VideoZoom.fitted(video: CGSize(width: 1920, height: 1080), in: CGSize(width: 551, height: 391))
        #expect(c.width == 1 && abs(c.height - 0.7927) < 0.001)
        var z = VideoZoom()
        z.zoom(to: 1.2, at: CGPoint(x: 0.1, y: 0.1), content: c)
        #expect(z.pan.height == 0 && z.pan.width > 0)
        z.zoom(to: 2.5, at: CGPoint(x: 0.5, y: 0.5), content: c)
        z.move(to: CGSize(width: -99, height: -99), content: c)
        // 影像下緣（畫面 0.5 + 平移 + 高度一半）正好貼齊畫面下緣
        #expect(abs(0.5 + z.pan.height + 2.5 * c.height / 2 - 1) < 0.0001)
        #expect(abs(z.pan.width + 0.75) < 0.0001)
        // 換到比例不同的格子
        #expect(z.clamped(content: CGSize(width: 0.5, height: 1)).pan.width == -0.125)
        #expect(VideoZoom.fitted(video: .zero, in: .zero) == CGSize(width: 1, height: 1))
    }

    /// Magic Mouse 慢慢滑：每次只有 1 像素也要能放大
    @Test func tinyStepsAccumulate() {
        var z = VideoZoom()
        for _ in 0..<70 { z.zoom(to: z.scale * VideoZoom.wheelFactor(up: 1, precise: true), at: CGPoint(x: 0.3, y: 0.3)) }
        #expect(z.scale > 1.9 && z.scale < 2.1)
    }

    @Test func limits() {
        var z = VideoZoom()
        z.zoom(to: 100, at: CGPoint(x: 0.5, y: 0.5))
        #expect(z.scale == 8)
        z.zoom(to: 0.1, at: .zero)
        #expect(z == VideoZoom())
        z.move(to: CGSize(width: 1, height: 1))   // 沒放大時不能移動
        #expect(z == VideoZoom())
    }

    @Test func wheel() {
        #expect(VideoZoom.wheelFactor(up: 0.1, precise: false) == 1.2)
        #expect(VideoZoom.wheelFactor(up: -3, precise: false) < 1)
        #expect(VideoZoom.wheelFactor(up: 0, precise: true) == 1)
        #expect(VideoZoom.wheelFactor(up: 5, precise: true) > 1)
    }
}
