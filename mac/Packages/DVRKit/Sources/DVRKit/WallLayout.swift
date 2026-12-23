import CoreGraphics
import Foundation

/// 監控牆（Apple TV）的分割方式。所有分割都剛好填滿 16:9 的電視，格子也都是 16:9。
public enum WallLayout {
    /// 6 與 8 分割是「一大加五小」「一大加七小」，第一支攝影機放大
    public static let capacities = [1, 4, 6, 8, 9, 16]

    /// 放得下所有攝影機的最小分割；超過 16 支時用 16 分割並分頁
    public static func automatic(count: Int) -> Int { capacities.first { $0 >= count } ?? 16 }

    public static func title(_ capacity: Int) -> String {
        switch capacity {
        case 1: "單一畫面"
        case 6: "6 分割（一大五小）"
        case 8: "8 分割（一大七小）"
        default: "\(capacity) 分割"
        }
    }

    public static func pages<T>(_ items: [T], capacity: Int) -> [[T]] {
        stride(from: 0, to: items.count, by: max(capacity, 1)).map { Array(items[$0..<min($0 + max(capacity, 1), items.count)]) }
    }

    /// 每一格在畫面中的位置（0–1 的比例）。平均分割沒放滿時，剩下的格子置中，不擠在左上角
    public static func cells(capacity: Int, count: Int) -> [CGRect] {
        let count = min(count, capacity)
        guard count > 0 else { return [] }
        if capacity == 6 || capacity == 8 {
            // n×n 的格線，左上角 (n-1)×(n-1) 合成一大格，其餘沿右側往下、再沿底部由左到右
            let n = capacity == 6 ? 3 : 4, u = 1 / CGFloat(n)
            var r = [CGRect(x: 0, y: 0, width: u * CGFloat(n - 1), height: u * CGFloat(n - 1))]
            r += (0..<(n - 1)).map { CGRect(x: u * CGFloat(n - 1), y: u * CGFloat($0), width: u, height: u) }
            r += (0..<n).map { CGRect(x: u * CGFloat($0), y: u * CGFloat(n - 1), width: u, height: u) }
            return Array(r.prefix(count))
        }
        let n = max(Int(Double(capacity).squareRoot().rounded(.up)), 1), u = 1 / CGFloat(n)
        let rows = (count + n - 1) / n
        let top = (1 - u * CGFloat(rows)) / 2
        return (0..<count).map { i in
            let row = i / n
            let inRow = min(count - row * n, n)
            let left = (1 - u * CGFloat(inRow)) / 2
            return CGRect(x: left + u * CGFloat(i % n), y: top + u * CGFloat(row), width: u, height: u)
        }
    }

    public enum Direction: Sendable { case up, down, left, right }

    /// 遙控器往某個方向移動時的下一格；那個方向沒有格子時為 nil
    public static func neighbor(of index: Int, _ direction: Direction, in cells: [CGRect]) -> Int? {
        guard cells.indices.contains(index) else { return nil }
        let from = cells[index], tiny = 0.001
        var best: (index: Int, distance: CGFloat, offset: CGFloat)?
        for (i, c) in cells.enumerated() where i != index {
            let distance: CGFloat = switch direction {
            case .left: from.minX - c.maxX
            case .right: c.minX - from.maxX
            case .up: from.minY - c.maxY
            case .down: c.minY - from.maxY
            }
            guard distance > -tiny else { continue }
            let horizontal = direction == .left || direction == .right
            // 同一排（列）有重疊的優先；左右移動時不跳到別列，上下移動時沒對齊的（置中的那一列）也可以到
            let overlap = horizontal ? min(from.maxY, c.maxY) - max(from.minY, c.minY) : min(from.maxX, c.maxX) - max(from.minX, c.minX)
            if horizontal, overlap < tiny { continue }
            let offset = horizontal ? abs(c.midY - from.midY) : abs(c.midX - from.midX)
            if best == nil || distance < best!.distance - tiny || (distance < best!.distance + tiny && offset < best!.offset - tiny) {
                best = (i, distance, offset)
            }
        }
        return best?.index
    }
}

/// 長時間顯示的螢幕保護：微幅位移（避免 OLED 烙印）與夜間調暗
public enum ScreenCare {
    /// 第 `step` 次位移的位置：沿著小方框走一圈，每次只移動一小段
    public static func shift(step: Int, radius: CGFloat) -> CGSize {
        let path: [(CGFloat, CGFloat)] = [(0, 0), (1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0), (-1, -1), (0, -1), (1, -1), (1, 0)]
        let p = path[((step % path.count) + path.count) % path.count]
        return CGSize(width: p.0 * radius, height: p.1 * radius)
    }

    /// 是否在夜間時段（可跨午夜，例如 22 點到 6 點）；起訖相同視為整天
    public static func isNight(hour: Int, from: Int, to: Int) -> Bool {
        if from == to { return true }
        return from < to ? (from..<to).contains(hour) : hour >= from || hour < to
    }
}
