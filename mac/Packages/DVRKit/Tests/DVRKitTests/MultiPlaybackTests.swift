import Foundation
import Testing
@testable import DVRKit

struct MultiPlaybackTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func range(_ type: String, _ a: TimeInterval, _ b: TimeInterval) -> DVRConnection.RecordRange {
        .init(type: type, start: t0.addingTimeInterval(a), end: t0.addingTimeInterval(b))
    }

    private func shows(_ d: PlaybackClock.Decision) -> Bool { if case .show = d { true } else { false } }

    /// 某一路那時沒有錄影，先送來一小時後的影格：不能拿它當起點
    @Test func laterRecordingDoesNotStartTheClock() {
        let c = PlaybackClock()
        c.reset(to: t0)
        #expect(!shows(c.decision(for: t0.addingTimeInterval(3600))))
        #expect(c.now == nil)
        #expect(shows(c.decision(for: t0.addingTimeInterval(-1))))   // 從前一個關鍵幀開始
        #expect(!shows(c.decision(for: t0.addingTimeInterval(3600))))
        #expect(c.isFarAhead(t0.addingTimeInterval(3600)))
        #expect(!c.isFarAhead(t0.addingTimeInterval(5)))
    }

    @Test func jumpsOverSharedGap() {
        let c = PlaybackClock()
        c.reset(to: t0)
        _ = c.decision(for: t0)
        c.jump(to: t0.addingTimeInterval(3600))
        #expect(shows(c.decision(for: t0.addingTimeInterval(3600))))
        #expect(!shows(c.decision(for: t0.addingTimeInterval(3660))))
    }

    @Test func mergesOverlappingRangesOfTheSameType() {
        let m = DVRConnection.RecordRange.merged([[range("schedule", 0, 100), range("motion", 20, 30)],
                                                  [range("schedule", 100, 200), range("motion", 25, 40)],
                                                  [range("schedule", 500, 600)]])
        #expect(m == [range("schedule", 0, 200), range("motion", 20, 40), range("schedule", 500, 600)])
        #expect(DVRConnection.RecordRange.merged([[], []]).isEmpty)
    }
}
