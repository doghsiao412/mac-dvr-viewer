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

    @Test func 後面沒有錄影或只差幾秒算完整() {
        #expect(!RecordingExporter.isMissing([range(0, 58)], after: t0 + 57, until: t0 + 600))
        #expect(!RecordingExporter.isMissing([range(0, 3600)], after: t0 + 598, until: t0 + 600))
        #expect(!RecordingExporter.isMissing([range(700, 900)], after: t0 + 57, until: t0 + 600))
        #expect(!RecordingExporter.isMissing([], after: t0 + 57, until: t0 + 600))
    }
}
