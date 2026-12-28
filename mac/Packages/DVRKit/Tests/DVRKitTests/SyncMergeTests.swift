import Foundation
import Testing
@testable import DVRKit

/// 多台裝置設定合併（純邏輯）
struct SyncMergeTests {
    typealias Map = [UUID: SyncRecord<String>]
    let a = UUID(), b = UUID(), c = UUID()
    func t(_ s: Double) -> Date { Date(timeIntervalSince1970: 1_000_000 + s) }

    @Test func updateStampsOnlyWhatChanged() {
        let r0: Map = SyncMerge.update([:], with: [a: "A", b: "B"], now: t(0))
        let r1 = SyncMerge.update(r0, with: [a: "A2"], now: t(5))
        #expect(r1[a] == SyncRecord(modified: t(5), created: t(0), value: "A2"))
        #expect(r1[b] == SyncRecord(modified: t(5), created: t(0), value: nil))   // 不見了＝刪除
        #expect(SyncMerge.update(r1, with: [a: "A2"], now: t(9)) == r1)           // 沒有改變就不動
    }

    @Test func editsOnDifferentDevicesBothSurvive() {
        let base: Map = SyncMerge.update([:], with: [a: "A", b: "B"], now: t(0))
        let phone1 = SyncMerge.update(base, with: [a: "A1", b: "B"], now: t(1))
        let phone2 = SyncMerge.update(base, with: [a: "A", b: "B", c: "C"], now: t(2))
        let m = SyncMerge.merge(phone1, phone2)
        #expect(m == SyncMerge.merge(phone2, phone1))
        #expect(m.mapValues(\.value) == [a: "A1", b: "B", c: "C"])
        #expect(SyncMerge.merge(m, phone1) == m)                                  // 重複收到不影響
    }

    @Test func deletionPropagatesAndLaterEditRevives() {
        let base: Map = SyncMerge.update([:], with: [a: "A"], now: t(0))
        let deleted = SyncMerge.update(base, with: [:], now: t(1))
        #expect(SyncMerge.merge(base, deleted)[a]?.value == nil)
        let edited = SyncMerge.update(base, with: [a: "A2"], now: t(2))
        #expect(SyncMerge.merge(edited, deleted)[a]?.value == "A2")
    }

    @Test func slowClockStillWinsAfterSeeingNewerRecord() {
        let cloud: Map = [a: SyncRecord(modified: t(100), created: t(0), value: "A")]
        let edited = SyncMerge.update(cloud, with: [a: "A2"], now: t(10))          // 這台的時鐘慢 90 秒
        #expect(SyncMerge.merge(cloud, edited)[a]?.value == "A2")
    }

    @Test func enablingSyncPrefersCloudForKnownItemsAndKeepsLocalOnly() {
        let cloud: Map = [a: SyncRecord(modified: t(0), created: t(0), value: "雲端"), b: SyncRecord(modified: t(0), created: t(0), value: nil)]
        let local: Map = SyncMerge.update([:], with: [a: "本機", b: "B", c: "只有本機"], now: SyncMerge.initialStamp)
        let m = SyncMerge.merge(local, cloud)
        #expect(m[a]?.value == "雲端")
        #expect(m[b]?.value == nil)
        #expect(m[c]?.value == "只有本機")
    }

    @Test func simultaneousDifferentEditsConverge() {
        let x: Map = [a: SyncRecord(modified: t(1), created: t(0), value: "X")], y: Map = [a: SyncRecord(modified: t(1), created: t(0), value: "Y")]
        #expect(SyncMerge.merge(x, y) == SyncMerge.merge(y, x))
        let gone: Map = [a: SyncRecord(modified: t(1), created: t(0), value: nil)]
        #expect(SyncMerge.merge(x, gone)[a]?.value == nil)
        #expect(SyncMerge.merge(gone, x)[a]?.value == nil)
    }

    @Test func sameDeviceAddedOnTwoPhonesIsKeptOnce() {
        let r: Map = [a: SyncRecord(modified: t(1), created: t(1), value: "host"), b: SyncRecord(modified: t(9), created: t(2), value: "HOST"),
                      c: SyncRecord(modified: t(3), created: t(3), value: "other")]
        let d = SyncMerge.removingDuplicates(r, now: t(20)) { $0.lowercased() }
        #expect(d.replaced == [b: a])
        #expect(d.records.compactMapValues(\.value) == [a: "host", c: "other"])
        #expect(SyncMerge.removingDuplicates(d.records, now: t(30)) { $0.lowercased() }.records == d.records)
    }

    @Test func pruningDropsOnlyOldDeletions() {
        let r: Map = [a: SyncRecord(modified: t(0), created: t(0), value: nil), b: SyncRecord(modified: t(50), created: t(0), value: nil),
                      c: SyncRecord(modified: t(0), created: t(0), value: "C")]
        #expect(Set(SyncMerge.pruning(r, deletedBefore: t(10)).keys) == [b, c])
    }

    @Test func rewritingStampsOnlyWhatChanged() {
        let r: Map = [a: SyncRecord(modified: t(100), created: t(0), value: "old"), b: SyncRecord(modified: t(1), created: t(1), value: "B"),
                      c: SyncRecord(modified: t(2), created: t(2), value: nil)]
        let n = SyncMerge.rewriting(r, now: t(10)) { $0 == "old" ? "new" : $0 }
        #expect(n[a]?.value == "new")
        #expect(n[a]!.modified > t(100))   // 時鐘較慢也要排在原本的紀錄之後
        #expect(n[b] == r[b] && n[c] == r[c])
        #expect(SyncMerge.merge(r, n) == n)
    }

    @Test func replacedChainsPointToTheSurvivor() {
        #expect(SyncMerge.resolved([a: b, b: c]) == [a: c, b: c])
        _ = SyncMerge.resolved([a: b, b: a])   // 壞資料繞成圈也要能結束
        #expect(SyncMerge.resolved([a: a]).isEmpty)
    }

    @Test func arrangedFollowsSyncedOrderThenLocalThenCreation() {
        let d = UUID(), e = UUID()
        let r: Map = [a: SyncRecord(modified: t(0), created: t(9), value: "A"), b: SyncRecord(modified: t(0), created: t(0), value: "B"),
                      c: SyncRecord(modified: t(0), created: t(0), value: nil), d: SyncRecord(modified: t(0), created: t(2), value: "D"),
                      e: SyncRecord(modified: t(0), created: t(1), value: "E")]
        #expect(SyncMerge.arranged(r, order: [b, c, b], current: [a, b]) == ["B", "A", "E", "D"])
    }

    @Test func shardsKeepEveryRecordInAtMostSixteenGroups() {
        let r: Map = Dictionary(uniqueKeysWithValues: (0..<500).map { (UUID(), SyncRecord(modified: t(0), created: t(0), value: "\($0)")) })
        let s = SyncMerge.shards(r)
        #expect(s.count <= 16)
        #expect(s.values.reduce(into: Map()) { $0.merge($1) { x, _ in x } } == r)
        #expect(SyncMerge.shards(r) == s)   // 分組固定：沒有改變就不用重寫
        #expect(s.allSatisfy { k, g in g.keys.allSatisfy { $0.uuidString.lowercased().hasPrefix(k) } })
    }
}
