import CoreGraphics
import Testing
@testable import DVRKit

struct WallLayoutTests {
    @Test func automaticPicksSmallestThatFits() {
        #expect([1, 2, 4, 5, 6, 7, 9, 10, 16, 40].map(WallLayout.automatic) == [1, 4, 4, 6, 6, 8, 9, 16, 16, 16])
    }

    @Test(arguments: WallLayout.capacities)
    func fullPageFillsScreenWithoutOverlap(_ n: Int) {
        let c = WallLayout.cells(capacity: n, count: n)
        #expect(c.count == n)
        #expect(abs(c.reduce(0) { $0 + $1.width * $1.height } - 1) < 0.0001)
        for r in c {
            #expect(abs(r.width - r.height) < 0.0001)   // 與螢幕同比例＝16:9
            #expect(r.minX > -0.0001 && r.minY > -0.0001 && r.maxX < 1.0001 && r.maxY < 1.0001)
        }
        for i in c.indices { for j in c.indices where j > i {
            let x = c[i].intersection(c[j])
            #expect(x.isNull || x.width < 0.0001 || x.height < 0.0001)
        } }
    }

    @Test func incompletePageIsCentered() {
        let two = WallLayout.cells(capacity: 4, count: 2)
        #expect(two.map(\.minY) == [0.25, 0.25])
        let three = WallLayout.cells(capacity: 4, count: 3)
        #expect(three[2].midX == 0.5)
    }

    /// 任何分割、任何數量，遙控器都走得到每一格
    @Test(arguments: WallLayout.capacities)
    func everyCellReachable(_ n: Int) {
        for count in 1...n {
            let c = WallLayout.cells(capacity: n, count: count)
            var seen: Set<Int> = [0], todo = [0]
            while let i = todo.popLast() {
                for d in [WallLayout.Direction.up, .down, .left, .right] {
                    if let k = WallLayout.neighbor(of: i, d, in: c), seen.insert(k).inserted { todo.append(k) }
                }
            }
            #expect(seen.count == count)
        }
    }

    @Test func movesStopAtEdges() {
        let c = WallLayout.cells(capacity: 9, count: 9)
        #expect(WallLayout.neighbor(of: 4, .right, in: c) == 5)
        #expect(WallLayout.neighbor(of: 5, .right, in: c) == nil)
        #expect(WallLayout.neighbor(of: 4, .up, in: c) == 1)
        #expect(WallLayout.neighbor(of: 0, .left, in: c) == nil)
        let six = WallLayout.cells(capacity: 6, count: 6)
        #expect(WallLayout.neighbor(of: 5, .up, in: six) == 2)   // 右下角往上是右側第二格
        #expect(WallLayout.neighbor(of: 3, .up, in: six) == 0)   // 底部往上是大格
    }

    @Test func pages() {
        #expect(WallLayout.pages(Array(1...10), capacity: 4) == [[1, 2, 3, 4], [5, 6, 7, 8], [9, 10]])
        #expect(WallLayout.pages([Int](), capacity: 4).isEmpty)
    }

    @Test func nightAcrossMidnight() {
        #expect(ScreenCare.isNight(hour: 23, from: 22, to: 6))
        #expect(ScreenCare.isNight(hour: 5, from: 22, to: 6))
        #expect(!ScreenCare.isNight(hour: 6, from: 22, to: 6))
        #expect(!ScreenCare.isNight(hour: 12, from: 22, to: 6))
        #expect(ScreenCare.isNight(hour: 13, from: 13, to: 14))
    }

    @Test func shiftIsSmallAndGradual() {
        let steps = (0...20).map { ScreenCare.shift(step: $0, radius: 8) }
        for (a, b) in zip(steps, steps.dropFirst()) {
            #expect(abs(a.width) <= 8 && abs(a.height) <= 8)
            #expect(abs(a.width - b.width) <= 8 && abs(a.height - b.height) <= 8 && a != b)
        }
    }
}
