import Foundation
import Testing
@testable import DVRKit

/// 下載途中斷線或停住：後面還有錄影才算不完整
struct ExportCompletenessTests {
    private let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    private func range(_ a: Double, _ b: Double) -> DVRConnection.RecordRange { DVRConnection.RecordRange(type: "SCHEDULE", start: t0 + a, end: t0 + b) }

    @Test func 後面還有錄影就是不完整() {
        #expect(RecordingExporter.isMissing([range(0, 3600)], after: t0 + 57, until: t0 + 600))
        #expect(RecordingExporter.isMissing([range(0, 57), range(300, 400)], after: t0 + 57, until: t0 + 600))
    }

    @Test func 下載到現在時不把還在錄的部分算成缺少() {
        // 10:00 下載 9:55–10:05：收到 10:00 左右停住，20 秒後查到的錄影又長了一點
        let limit = RecordingExporter.checkLimit(end: t0 + 600, began: t0 + 300)
        #expect(!RecordingExporter.isMissing([range(0, 325)], after: t0 + 299, until: limit))
        // 真的在中途斷掉仍要算不完整
        #expect(RecordingExporter.isMissing([range(0, 325)], after: t0 + 100, until: limit))
        // 過去的錄影不受影響
        #expect(RecordingExporter.checkLimit(end: t0 + 600, began: t0 + 9000) == t0 + 600)
    }

    @Test func 後面沒有錄影或只差幾秒算完整() {
        #expect(!RecordingExporter.isMissing([range(0, 58)], after: t0 + 57, until: t0 + 600))
        #expect(!RecordingExporter.isMissing([range(0, 3600)], after: t0 + 598, until: t0 + 600))
        #expect(!RecordingExporter.isMissing([range(700, 900)], after: t0 + 57, until: t0 + 600))
        #expect(!RecordingExporter.isMissing([], after: t0 + 57, until: t0 + 600))
    }
}
