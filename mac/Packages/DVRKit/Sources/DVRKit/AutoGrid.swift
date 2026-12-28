import CoreGraphics
import Foundation

/// 自動分割：依攝影機數量與畫面大小決定每列放幾格，不留空格，每格都是 16:9。
/// 排在前面的攝影機可能比較大，例如 5 支是上面兩大、下面三小。
public enum AutoGrid {
    /// 每列的格數，由少到多（前面的格子較大）。先讓最小的那一格盡量大，一樣大時選總面積大的
    public static func rows(count: Int, in size: CGSize, spacing: CGFloat) -> [Int] {
        guard count > 0, size.width > 0, size.height > 0 else { return count > 0 ? [count] : [] }
        var best: (rows: [Int], smallest: CGFloat, area: CGFloat)?
        func visit(_ rows: [Int], left: Int) {
            guard left > 0 else {
                let f = frames(rows: rows, in: size, spacing: spacing)
                let smallest = f.map(\.width).min() ?? 0
                let area = f.reduce(0) { $0 + $1.width * $1.height }
                if let b = best, smallest < b.smallest - 0.5 || (smallest <= b.smallest + 0.5 && area <= b.area) { return }
                best = (rows, smallest, area)
                return
            }
            for n in (rows.last ?? 1)..<(left + 1) where n == left || left - n >= n { visit(rows + [n], left: left - n) }
        }
        visit([], left: count)
        return best?.rows ?? [count]
    }

    /// 每一格的位置：rows 為每列的格數，各列都用滿寬度（16:9），超出高度時整體等比縮小並置中
    public static func frames(rows: [Int], in size: CGSize, spacing: CGFloat) -> [CGRect] {
        let natural = rows.map { (size.width - spacing * CGFloat($0 - 1)) / CGFloat($0) }
        let gaps = spacing * CGFloat(rows.count - 1)
        let scale = min(1, (size.height - gaps) / max(natural.reduce(0, +) * 9 / 16, 1))
        let widths = natural.map { max($0 * scale, 0) }
        var y = (size.height - widths.reduce(0, +) * 9 / 16 - gaps) / 2
        var out: [CGRect] = []
        for (n, w) in zip(rows, widths) {
            let x = (size.width - w * CGFloat(n) - spacing * CGFloat(n - 1)) / 2
            for c in 0..<n { out.append(CGRect(x: x + CGFloat(c) * (w + spacing), y: y, width: w, height: w * 9 / 16)) }
            y += w * 9 / 16 + spacing
        }
        return out
    }
}
