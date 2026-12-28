import Foundation
import Testing
@testable import DVRKit

struct TypedTimeTests {
    static let zone = DVRTimeZone(fixedOffset: 8 * 3600)
    static func at(_ s: String) -> Date { zone.date(fromLocalString: s)! }
    static let day = at("2026-12-27 00:00:00"), now = at("2026-12-28 15:00:00")

    static func parse(_ s: String) -> String {
        do { return zone.localString(from: try TypedTime.parse(s, day: day, zone: zone, latest: now)) } catch { return "\(error)" }
    }

    @Test(arguments: [
        ("14:05:30", "2026-12-27 14:05:30"), ("140530", "2026-12-27 14:05:30"), ("14：05：30", "2026-12-27 14:05:30"),
        ("9:05", "2026-12-27 09:05:00"), ("905", "2026-12-27 09:05:00"), ("90507", "2026-12-27 09:05:07"),
        ("14 05 30", "2026-12-27 14:05:30"), ("14點5分30秒", "2026-12-27 14:05:30"), ("14 : 05 : 30", "2026-12-27 14:05:30"),
        ("下午2:05:30", "2026-12-27 14:05:30"), ("2:05:30 PM", "2026-12-27 14:05:30"), ("上午12:00:01", "2026-12-27 00:00:01"),
        ("下午12:30", "2026-12-27 12:30:00"), ("下午3點", "2026-12-27 15:00:00"), ("00:00:00", "2026-12-27 00:00:00"),
        ("12/25 14:05:30", "2026-12-25 14:05:30"), ("12月25日 14:05:30", "2026-12-25 14:05:30"), ("12月25日下午2點5分30秒", "2026-12-25 14:05:30"),
        ("2026-12-25 14:05:30", "2026-12-25 14:05:30"), ("2026/12/25 14:05", "2026-12-25 14:05:00"), ("2026-12-25T14:05:30", "2026-12-25 14:05:30"),
        ("2026 12 25 14 05 30", "2026-12-25 14:05:30"), ("20261225 140530", "2026-12-25 14:05:30"), ("20261225140530", "2026-12-25 14:05:30"),
        ("26/12/25 1:02:03", "2026-12-25 01:02:03"), ("115/12/25 1:02:03", "2026-12-25 01:02:03"),
        ("12/25", "2026-12-25 00:00:00"), ("2026-12-28 14:59:59", "2026-12-28 14:59:59"),
        ("12/31 08:00:00", "2025-12-31 08:00:00"),   // 今年還沒到：前一年
    ])
    func understood(_ input: String, _ expected: String) { #expect(Self.parse(input) == expected) }

    @Test(arguments: ["", "abc", "25:00", "12:60", "12:00:61", "2026-02-30 10:00", "13/40 10:00", "14", "1:2:3:4", "14:05 15:06", "下午", "上午13:00", "123456789", ":", "12-", "--5", "١٤:٠٥:٣٠"])
    func rejected(_ input: String) { #expect(Self.parse(input) == TypedTime.Failure.notUnderstood.description) }

    @Test(arguments: ["2026-12-28 15:00:01", "2027-01-01 00:00"])
    func future(_ input: String) { #expect(Self.parse(input) == TypedTime.Failure.notRecordedYet.description) }

    /// 輸入的是 DVR 的時間，與這台裝置的時區無關
    @Test func usesRecorderZone() throws {
        let ny = DVRTimeZone(fixedOffset: -5 * 3600)
        let d = try TypedTime.parse("14:05:30", day: ny.date(fromLocalString: "2026-12-26 00:00:00")!, zone: ny, latest: Self.now)
        #expect(ny.localString(from: d) == "2026-12-26 14:05:30")
    }
}
