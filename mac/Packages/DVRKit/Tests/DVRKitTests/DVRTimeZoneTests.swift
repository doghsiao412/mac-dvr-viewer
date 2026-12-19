import Foundation
import Testing
@testable import DVRKit

/// DVR 時區（POSIX TZ 字串）的解析與換算
struct DVRTimeZoneTests {
    /// DVR 網頁 js/app/System/dateAndTime.js 的全部時區（2021 版韌體）
    static let dvrZones = [
        "GMT+12",
        "GMT+11",
        "HAST10HADT,M3.2.0,M11.1.0",
        "AKST9AKDT,M3.2.0,M11.1.0",
        "PST8PDT,M3.2.0,M11.1.0",
        "MST7MDT,M3.2.0,M11.1.0",
        "CST6CDT,M3.2.0,M11.1.0",
        "CST6CDT,M4.1.0,M10.5.0",
        "CST5CDT,M3.2.0/0,M11.1.0/1",
        "EST5EDT,M3.2.0,M11.1.0",
        "VET4:30",
        "CST4CDT,M3.2.0,M11.1.0",
        "AMT4AMST,M10.3.0/0,M2.3.0/0",
        "AST4",
        "PYT4PYST,M10.1.0/0,M4.2.0/0",
        "CLT4CLST,M10.2.0/0,M3.2.0/0",
        "NST3:30NDT,M3.2.0,M11.1.0",
        "BRT3BRST,M10.3.0/0,M2.3.0/0",
        "ART3",
        "WGT3WGST,M3.5.6/22,M10.5.6/23",
        "UYT3UYST,M10.1.0,M3.2.0",
        "FNT2",
        "AZOT1AZOST,M3.5.0/0,M10.5.0/1",
        "GMT0BST,M3.5.0/1,M10.5.0",
        "CET-1CEST,M3.5.0,M10.5.0/3",
        "WAT-1WAST,M9.1.0,M4.1.0",
        "EET-2EEST,M3.5.0/3,M10.5.0/4",
        "EET-2",
        "IST-2IDT,M3.5.5/2,M10.5.0/2",
        "SAST-2",
        "EET-2EEST,M3.5.0/0,M10.5.0/0",
        "EET-2EEST,M3.5.5/0,M10.5.5/0",
        "AST-3",
        "MSK-3",
        "IRST-3:30IRDT-4:30,J80/0,J264/0",
        "AZT-4AZST,M3.5.0/4,M10.5.0/5",
        "GST-4",
        "AFT-4:30",
        "PKT-5",
        "IST-5:30",
        "NPT-5:45",
        "ALMT-6",
        "MMT-6:30",
        "WIT-7",
        "CST-8",
        "WST-8",
        "JST-9",
        "CST-9:30",
        "CST-9:30CST,M10.1.0,M4.1.0/3",
        "YAKT-10",
        "EST-10EST,M10.1.0,M4.1.0/3",
        "SBT-11",
        "NFT-11:30",
        "NZST-12NZDT,M9.5.0,M4.1.0/3",
        "FJT-12FJST,M10.5.0,M1.3.0/3",
        "PETT-12PETST,M3.5.0,M10.5.0/3",
        "MHT-12",
        "CHAST-12:45CHADT,M9.5.0/2:45,M4.1.0/3:45",
        "TOT-13",
        "SST-13SDT,M9.5.0/3,M4.1.0/4"
    ]

    func utc(_ s: String) -> Date {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f.date(from: s)!
    }

    @Test func allDVRZonesParse() {
        #expect(Self.dvrZones.count == 60)
        for z in Self.dvrZones {
            #expect(DVRTimeZone(posix: z, daylightEnabled: true) != nil, "\(z)")
            #expect(DVRTimeZone(posix: z, daylightEnabled: false) != nil, "\(z)")
        }
    }

    @Test func rejectsGarbage() {
        for z in ["", "8", "AB-8", "CST", "CST-8,", "PST8PDT,M13.1.0,M11.1.0", "PST8PDT,M3.2.0"] {
            #expect(DVRTimeZone(posix: z, daylightEnabled: true) == nil, "\(z)")
        }
    }

    @Test func taiwanIsUTCPlus8() throws {
        let tz = try #require(DVRTimeZone(posix: "CST-8", daylightEnabled: false))
        #expect(tz.standardOffset == 8 * 3600)
        #expect(tz.label() == "UTC+8")
        #expect(tz.date(fromLocalString: "2026-12-19 10:00:00") == utc("2026-12-19 02:00:00"))
        #expect(tz.localString(from: utc("2026-12-19 16:30:00")) == "2026-12-20 00:30:00")
        #expect(tz.startOfDay(for: utc("2026-12-19 16:30:00")) == utc("2026-12-19 16:00:00"))
        #expect(tz.startOfDay(fromLocalDate: "2026-12-20") == utc("2026-12-19 16:00:00"))
    }

    @Test func posixSignIsInverted() throws {
        #expect(try #require(DVRTimeZone(posix: "GMT+12", daylightEnabled: false)).standardOffset == -12 * 3600)
        #expect(try #require(DVRTimeZone(posix: "VET4:30", daylightEnabled: false)).label() == "UTC−4:30")
        #expect(try #require(DVRTimeZone(posix: "NPT-5:45", daylightEnabled: false)).label() == "UTC+5:45")
    }

    @Test func daylightSwitchOffMeansStandardAllYear() throws {
        let tz = try #require(DVRTimeZone(posix: "PST8PDT,M3.2.0,M11.1.0", daylightEnabled: false))
        #expect(tz.secondsFromGMT(for: utc("2026-07-01 12:00:00")) == -8 * 3600)
        #expect(tz.secondsFromGMT(for: utc("2026-01-01 12:00:00")) == -8 * 3600)
    }

    @Test func usTransitionsExact() throws {
        let tz = try #require(DVRTimeZone(posix: "PST8PDT,M3.2.0,M11.1.0", daylightEnabled: true))
        // 2026-03-08 02:00 PST 開始、2026-11-01 02:00 PDT 結束
        #expect(tz.secondsFromGMT(for: utc("2026-03-08 09:59:59")) == -8 * 3600)
        #expect(tz.secondsFromGMT(for: utc("2026-03-08 10:00:00")) == -7 * 3600)
        #expect(tz.secondsFromGMT(for: utc("2026-11-01 08:59:59")) == -7 * 3600)
        #expect(tz.secondsFromGMT(for: utc("2026-11-01 09:00:00")) == -8 * 3600)
        // 夏令時間開始當天只有 23 小時
        let (s, e) = DVRConnection.dayInterval(utc("2026-03-08 20:00:00"), tz)
        #expect(s == utc("2026-03-08 08:00:00"))
        #expect(e.timeIntervalSince(s) == 23 * 3600 - 1)
        #expect(tz.localString(from: e) == "2026-03-08 23:59:59")
    }

    @Test func iranJulianRules() throws {
        let tz = try #require(DVRTimeZone(posix: "IRST-3:30IRDT-4:30,J80/0,J264/0", daylightEnabled: true))
        #expect(tz.secondsFromGMT(for: utc("2026-01-10 00:00:00")) == 3 * 3600 + 1800)
        #expect(tz.secondsFromGMT(for: utc("2026-05-10 00:00:00")) == 4 * 3600 + 1800)
        // J80 = 3/21 00:00 當地（+3:30）= 3/20 20:30 UTC
        #expect(tz.secondsFromGMT(for: utc("2026-03-20 20:29:59")) == 3 * 3600 + 1800)
        #expect(tz.secondsFromGMT(for: utc("2026-03-20 20:30:00")) == 4 * 3600 + 1800)
    }

    /// 規則與現行系統時區表一致的時區：逐小時比對三年
    @Test(arguments: [
        ("PST8PDT,M3.2.0,M11.1.0", "America/Los_Angeles"),
        ("EST5EDT,M3.2.0,M11.1.0", "America/New_York"),
        ("CET-1CEST,M3.5.0,M10.5.0/3", "Europe/Paris"),
        ("GMT0BST,M3.5.0/1,M10.5.0", "Europe/London"),
        ("EET-2EEST,M3.5.0/3,M10.5.0/4", "Europe/Helsinki"),
        ("EST-10EST,M10.1.0,M4.1.0/3", "Australia/Sydney"),
        ("NZST-12NZDT,M9.5.0,M4.1.0/3", "Pacific/Auckland"),
        ("CHAST-12:45CHADT,M9.5.0/2:45,M4.1.0/3:45", "Pacific/Chatham"),
        ("CST-8", "Asia/Taipei"),
        ("JST-9", "Asia/Tokyo"),
        ("IST-5:30", "Asia/Kolkata"),
    ])
    func matchesSystemZone(posix: String, identifier: String) throws {
        let tz = try #require(DVRTimeZone(posix: posix, daylightEnabled: true))
        let sys = try #require(TimeZone(identifier: identifier))
        var t = utc("2025-01-01 00:00:00")
        let end = utc("2028-01-01 00:00:00")
        var mismatches = 0
        while t < end {
            if tz.secondsFromGMT(for: t) != sys.secondsFromGMT(for: t) { mismatches += 1 }
            t = t.addingTimeInterval(3600)
        }
        #expect(mismatches == 0, "\(posix) vs \(identifier)")
    }

    @Test(arguments: ["PST8PDT,M3.2.0,M11.1.0", "NZST-12NZDT,M9.5.0,M4.1.0/3", "CST-8", "CHAST-12:45CHADT,M9.5.0/2:45,M4.1.0/3:45"])
    func localStringRoundTrips(posix: String) throws {
        let tz = try #require(DVRTimeZone(posix: posix, daylightEnabled: true))
        var t = utc("2026-01-01 00:17:00")
        while t < utc("2027-01-01 00:00:00") {
            let s = tz.localString(from: t)
            #expect(tz.date(fromLocalString: s) == t || tz.isDaylightSavingTime(for: t) != tz.isDaylightSavingTime(for: t.addingTimeInterval(-3600)), "\(posix) \(s)")
            t = t.addingTimeInterval(3 * 3600 + 17 * 60)
        }
    }

    @Test func parsesTimeConfigResponse() throws {
        let xml = #"<?xml version="1.0" encoding="UTF-8"?><response><status>success</status><content><timezoneInfo><timeZone><![CDATA[CST-8]]></timeZone><daylightSwitch>false</daylightSwitch></timezoneInfo><synchronizeInfo><type>NTP</type></synchronizeInfo></content></response>"#
        let root = try DVRXMLElement.parse(Data(xml.utf8))
        let tz = try #require(DVRTimeZone(timeConfig: root))
        #expect(tz.posix == "CST-8")
        #expect(tz.standardOffset == 8 * 3600)
        #expect(!tz.daylightEnabled)
    }

    @Test func differsFromDevice() throws {
        let taipei = try #require(TimeZone(identifier: "Asia/Taipei"))
        let tokyo = try #require(TimeZone(identifier: "Asia/Tokyo"))
        let tz = try #require(DVRTimeZone(posix: "CST-8", daylightEnabled: false))
        #expect(!tz.differs(from: taipei))
        #expect(tz.differs(from: tokyo))
    }
}
