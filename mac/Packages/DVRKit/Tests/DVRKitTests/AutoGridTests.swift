import CoreGraphics
import Testing
@testable import DVRKit

struct AutoGridTests {
    static let sizes = [CGSize(width: 1400, height: 800), CGSize(width: 900, height: 620), CGSize(width: 2300, height: 900), CGSize(width: 600, height: 1000)]

    /// 任何數量、任何視窗大小：每支都看得到、16:9、不超出、不重疊
    @Test(arguments: 1...16, sizes)
    func fitsWithoutOverlap(_ n: Int, _ size: CGSize) {
        let f = AutoGrid.frames(rows: AutoGrid.rows(count: n, in: size, spacing: 2), in: size, spacing: 2)
        #expect(f.count == n)
        for r in f {
            #expect(abs(r.width * 9 / 16 - r.height) < 0.01 && r.width > 60)
            #expect(r.minX > -0.01 && r.minY > -0.01 && r.maxX < size.width + 0.01 && r.maxY < size.height + 0.01)
        }
        for i in f.indices { for j in f.indices where j > i {
            let x = f[i].intersection(f[j])
            #expect(x.isNull || x.width < 0.01 || x.height < 0.01)
        } }
        // 前面的不會比後面的小
        for (a, b) in zip(f, f.dropFirst()) { #expect(a.width >= b.width - 0.01) }
    }

    @Test func commonCounts() {
        let s = CGSize(width: 1400, height: 800)
        func rows(_ n: Int) -> [Int] { AutoGrid.rows(count: n, in: s, spacing: 2) }
        #expect(rows(1) == [1])
        #expect(rows(4) == [2, 2])
        #expect(rows(5) == [2, 3])
        #expect(rows(8) == [2, 3, 3])
        #expect(rows(9) == [3, 3, 3])
        #expect(rows(16) == [4, 4, 4, 4])
    }

    /// 方向鍵走得到每一格
    @Test(arguments: 1...16)
    func everyTileReachable(_ n: Int) {
        let s = CGSize(width: 1400, height: 800)
        let f = AutoGrid.frames(rows: AutoGrid.rows(count: n, in: s, spacing: 2), in: s, spacing: 2)
        var seen: Set<Int> = [0], todo = [0]
        while let i = todo.popLast() {
            for d in [WallLayout.Direction.up, .down, .left, .right] {
                if let k = WallLayout.neighbor(of: i, d, in: f), seen.insert(k).inserted { todo.append(k) }
            }
        }
        #expect(seen.count == n)
    }

    @Test func emptyAndZeroSize() {
        #expect(AutoGrid.rows(count: 0, in: CGSize(width: 100, height: 100), spacing: 2).isEmpty)
        #expect(AutoGrid.rows(count: 3, in: .zero, spacing: 2) == [3])
    }

    /// 手機直放：放得下就整列，放不下才兩支一列
    @Test func stackedForPortrait() {
        func rows(_ n: Int, _ height: CGFloat) -> [Int]? { AutoGrid.stacked(count: n, width: 402, height: height, spacing: 4) }
        #expect(rows(2, 470) == [1, 1])
        #expect(rows(3, 470) == [1, 2])
        #expect(rows(4, 470) == [2, 2])
        #expect(rows(5, 470) == [1, 2, 2])
        #expect(rows(6, 470) == [2, 2, 2])
        #expect(rows(6, 200) == nil)
    }
}
