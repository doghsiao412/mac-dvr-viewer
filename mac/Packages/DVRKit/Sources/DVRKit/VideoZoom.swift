import CoreGraphics
import Foundation

/// 影像的數位縮放（1–8 倍）。平移以畫面大小的比例記錄，格子變大變小時看到的位置不變
public struct VideoZoom: Equatable, Sendable {
    public static let maxScale: CGFloat = 8

    public private(set) var scale: CGFloat = 1
    /// 影像中心離畫面中心多遠（1＝整個畫面的寬或高）
    public private(set) var pan: CGSize = .zero

    public init() {}

    /// 看得出有放大（極小的倍率不算，但要保留：Magic Mouse 慢慢滑時一次只有 1 像素，要能累積）
    public var isZoomed: Bool { scale > 1.01 }

    /// 縮放到 `target` 倍，讓 `anchor`（畫面左上角 0,0、右下角 1,1）下方的那一點留在原位。
    /// `content`：沒放大時影像佔畫面的寬、高比例（比例不同會留黑邊，小於 1），見 `fitted`
    public mutating func zoom(to target: CGFloat, at anchor: CGPoint, content: CGSize = CGSize(width: 1, height: 1)) {
        let z = min(max(target, 1), Self.maxScale)
        guard z > 1.0001 else { self = VideoZoom(); return }
        let k = 1 - z / scale
        let moved = CGSize(width: pan.width + (anchor.x - 0.5 - pan.width) * k,
                           height: pan.height + (anchor.y - 0.5 - pan.height) * k)
        scale = z
        move(to: moved, content: content)
    }

    /// 平移；不會拖出影像邊界。影像還沒放大到蓋滿的那個方向固定置中
    public mutating func move(to p: CGSize, content: CGSize = CGSize(width: 1, height: 1)) {
        let x = max(0, (scale * content.width - 1) / 2), y = max(0, (scale * content.height - 1) / 2)
        pan = CGSize(width: min(max(p.width, -x), x), height: min(max(p.height, -y), y))
    }

    /// 格子或影像的比例變了之後，把平移收回影像範圍內
    public func clamped(content: CGSize) -> VideoZoom {
        var z = self
        z.move(to: pan, content: content)
        return z
    }

    /// 影像完整放進畫面（保持比例）時，佔畫面的寬、高比例
    public static func fitted(video: CGSize, in view: CGSize) -> CGSize {
        guard video.width > 0, video.height > 0, view.width > 0, view.height > 0 else { return CGSize(width: 1, height: 1) }
        let k = min(view.width / video.width, view.height / video.height)
        return CGSize(width: video.width * k / view.width, height: video.height * k / view.height)
    }

    /// 滾輪一次事件要縮放幾倍（`up` 正值＝往上滾＝放大）。`precise`：觸控板與 Magic Mouse，以像素計
    public static func wheelFactor(up: CGFloat, precise: Bool) -> CGFloat {
        if up == 0 { return 1 }
        return precise ? exp(up * 0.01) : (up > 0 ? 1.2 : 1 / 1.2)
    }
}
