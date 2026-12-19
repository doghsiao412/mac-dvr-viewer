import Foundation

/// DVR 自己設定的時區（`queryTimeCfg` 的 `timezoneInfo/timeZone`＋`daylightSwitch`）。
///
/// DVR 以 POSIX TZ 字串表示時區（DVR 網頁 `js/app/System/dateAndTime.js` 的清單，共 60 種），例如：
/// `CST-8`（台灣，UTC+8）、`PST8PDT,M3.2.0,M11.1.0`（美西，含夏令時間規則）、`IRST-3:30IRDT-4:30,J80/0,J264/0`。
/// POSIX 的時差正負號與一般相反：`CST-8` 是 UTC+8。
///
/// 夏令時間依 **DVR 字串裡的規則**計算，不用系統時區表：DVR 的時鐘照它自己的規則走
/// （例如當地已取消夏令時間，但 DVR 仍開著「夏令時間」時，DVR 時間仍會調整）。
///
/// 錄影清單（`queryChlRecLog`）、有錄影的日期（`queryDatesExistRec`）是 DVR 當地時間，
/// 回放串流與訊框時間是 UTC：兩者之間的換算一律經過這裡。
public struct DVRTimeZone: Sendable, Hashable {
    /// 原始 POSIX 字串
    public let posix: String
    /// DVR 的「夏令時間」開關
    public let daylightEnabled: Bool
    /// 標準時間的時差（秒，UTC 以東為正）
    public let standardOffset: Int
    /// 夏令時間的時差與起訖規則（沒有夏令時間或 DVR 關閉時為 nil）
    let daylight: Daylight?
    /// 只有退回裝置時區時才有：夏令時間交給系統時區表
    var foundationZone: TimeZone?

    struct Daylight: Sendable, Hashable {
        let offset: Int
        let start: Rule
        let end: Rule
    }

    /// 轉換日：`Mm.w.d`（第 m 月第 w 個星期 d，w=5 表示最後一個）、`Jn`（1–365，不計 2/29）、`n`（0–365，計 2/29）
    struct Rule: Sendable, Hashable {
        enum Day: Sendable, Hashable {
            case monthWeekDay(month: Int, week: Int, weekday: Int)
            case julianNoLeap(Int)
            case zeroBased(Int)
        }
        let day: Day
        /// 當地時間（轉換前生效的時差）的秒數，預設 02:00
        let time: Int
    }

    // MARK: - 解析

    /// 解析 DVR 的 POSIX TZ 字串；格式不認得時回傳 nil（呼叫端退回裝置時區）
    public init?(posix raw: String, daylightEnabled: Bool) {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var p = Parser(Array(s.unicodeScalars))
        guard p.name() != nil, let std = p.offset() else { return nil }
        posix = s
        self.daylightEnabled = daylightEnabled
        standardOffset = -std
        guard !p.atEnd else { daylight = nil; return }
        // 夏令時間部分
        guard p.name() != nil else { return nil }
        var dstOffset = standardOffset + 3600
        if !p.atEnd, p.peek != ",", let o = p.offset() { dstOffset = -o }
        var start = Rule(day: .monthWeekDay(month: 3, week: 2, weekday: 0), time: 7200)   // 沒寫規則時：美國規則
        var end = Rule(day: .monthWeekDay(month: 11, week: 1, weekday: 0), time: 7200)
        if p.eat(",") {
            guard let a = p.rule(), p.eat(","), let b = p.rule() else { return nil }
            start = a
            end = b
        }
        guard p.atEnd else { return nil }
        daylight = daylightEnabled ? Daylight(offset: dstOffset, start: start, end: end) : nil
    }

    /// 固定時差的時區（測試、與裝置時區相同時的退回值）
    public init(fixedOffset seconds: Int) {
        posix = "UTC"
        daylightEnabled = false
        standardOffset = seconds
        daylight = nil
    }

    /// 退回值：裝置目前的時區（讀不到 DVR 設定時；用系統時區表計算夏令時間）
    public static var device: DVRTimeZone {
        var z = DVRTimeZone(fixedOffset: TimeZone.current.secondsFromGMT())
        z.foundationZone = TimeZone.current
        return z
    }

    /// `queryTimeCfg` 回應 → DVR 時區
    public init?(timeConfig root: DVRXMLElement) {
        guard let tz = root.text("content/timezoneInfo/timeZone"), !tz.isEmpty else { return nil }
        self.init(posix: tz, daylightEnabled: root.text("content/timezoneInfo/daylightSwitch") == "true")
    }

    private struct Parser {
        let c: [Unicode.Scalar]
        var i = 0
        init(_ c: [Unicode.Scalar]) { self.c = c }
        var atEnd: Bool { i >= c.count }
        var peek: Unicode.Scalar? { atEnd ? nil : c[i] }

        mutating func eat(_ ch: Unicode.Scalar) -> Bool {
            guard peek == ch else { return false }
            i += 1
            return true
        }

        /// 名稱：3 個以上英文字母，或 `<…>`
        mutating func name() -> String? {
            if eat("<") {
                let s = i
                while let ch = peek, ch != ">" { i += 1 }
                guard eat(">") else { return nil }
                return String(String.UnicodeScalarView(c[s..<(i - 1)]))
            }
            let s = i
            while let ch = peek, CharacterSet.letters.contains(ch) { i += 1 }
            return i - s >= 3 ? String(String.UnicodeScalarView(c[s..<i])) : nil
        }

        mutating func number() -> Int? {
            let s = i
            while let ch = peek, ("0"..."9").contains(ch) { i += 1 }
            return i > s ? Int(String(String.UnicodeScalarView(c[s..<i]))) : nil
        }

        /// `[+-]hh[:mm[:ss]]` → 秒（POSIX 正負號：UTC 以西為正）
        mutating func offset() -> Int? {
            var sign = 1
            if eat("-") { sign = -1 } else { _ = eat("+") }
            guard let h = number(), h <= 167 else { return nil }
            var sec = h * 3600
            if eat(":") {
                guard let m = number(), m < 60 else { return nil }
                sec += m * 60
                if eat(":") {
                    guard let ss = number(), ss < 60 else { return nil }
                    sec += ss
                }
            }
            return sign * sec
        }

        mutating func rule() -> Rule? {
            let day: Rule.Day
            if eat("M") {
                guard let m = number(), (1...12).contains(m), eat("."),
                      let w = number(), (1...5).contains(w), eat("."),
                      let d = number(), (0...6).contains(d) else { return nil }
                day = .monthWeekDay(month: m, week: w, weekday: d)
            } else if eat("J") {
                guard let n = number(), (1...365).contains(n) else { return nil }
                day = .julianNoLeap(n)
            } else {
                guard let n = number(), (0...365).contains(n) else { return nil }
                day = .zeroBased(n)
            }
            var time = 7200
            if eat("/") {
                guard let t = offset() else { return nil }
                time = t
            }
            return Rule(day: day, time: time)
        }
    }

    // MARK: - 時差

    /// 指定時刻 DVR 使用的時差（秒，UTC 以東為正）
    public func secondsFromGMT(for date: Date) -> Int {
        if let fz = foundationZone { return fz.secondsFromGMT(for: date) }
        return isDaylight(at: Int64(date.timeIntervalSince1970.rounded(.down))) ? daylight!.offset : standardOffset
    }

    /// 指定時刻 DVR 是否在夏令時間
    public func isDaylightSavingTime(for date: Date) -> Bool {
        if let fz = foundationZone { return fz.isDaylightSavingTime(for: date) }
        return isDaylight(at: Int64(date.timeIntervalSince1970.rounded(.down)))
    }

    private func isDaylight(at t: Int64) -> Bool {
        guard let d = daylight else { return false }
        let year = Self.civil(fromDays: Self.floorDiv(t + Int64(standardOffset), 86400)).year
        // 轉換時間以「轉換前生效的時差」的當地時間表示
        let start = Self.transitionWall(d.start, year: year) - Int64(standardOffset)
        let end = Self.transitionWall(d.end, year: year) - Int64(d.offset)
        return start < end ? (t >= start && t < end) : (t >= start || t < end)   // 南半球：跨年
    }

    /// 某時刻的固定時差時區（顯示與日曆計算用；夏令時間轉換當天只有轉換前或後其中一段正確）
    public func timeZone(for date: Date) -> TimeZone {
        if let fz = foundationZone { return fz }
        return TimeZone(secondsFromGMT: secondsFromGMT(for: date)) ?? TimeZone(secondsFromGMT: standardOffset)!
    }

    /// 顯示用，例如「UTC+8」「UTC−3:30」（依指定時刻，含夏令時間）
    public func label(at date: Date = Date()) -> String {
        let o = secondsFromGMT(for: date)
        let h = abs(o) / 3600, m = abs(o) % 3600 / 60
        return "UTC" + (o < 0 ? "−" : "+") + "\(h)" + (m > 0 ? String(format: ":%02d", m) : "")
    }

    /// 與指定時區在指定時刻的時差是否不同（判斷是否要提示「以 DVR 時區顯示」）
    public func differs(from tz: TimeZone, at date: Date = Date()) -> Bool {
        secondsFromGMT(for: date) != tz.secondsFromGMT(for: date)
    }

    // MARK: - 當地時間 ↔ UTC

    /// DVR 當地時間（掛鐘時間，以「假裝是 UTC」的 Date 表示）→ 真正的時刻。
    /// 不存在的時間（夏令時間開始時跳過的那一小時）照標準時間換算；重複的那一小時取夏令時間那一次。
    public func date(fromWallClock wall: Date) -> Date {
        let w = wall.timeIntervalSince1970
        if let fz = foundationZone {
            let guess = Date(timeIntervalSince1970: w - Double(fz.secondsFromGMT(for: wall)))
            return Date(timeIntervalSince1970: w - Double(fz.secondsFromGMT(for: guess)))
        }
        if let d = daylight {
            let asDST = Date(timeIntervalSince1970: w - Double(d.offset))
            if isDaylightSavingTime(for: asDST) { return asDST }
        }
        return Date(timeIntervalSince1970: w - Double(standardOffset))
    }

    /// 真正的時刻 → DVR 當地掛鐘時間（以「假裝是 UTC」的 Date 表示）
    public func wallClock(from date: Date) -> Date {
        date.addingTimeInterval(Double(secondsFromGMT(for: date)))
    }

    /// DVR 當地時間字串 "yyyy-MM-dd HH:mm:ss" → 時刻
    public func date(fromLocalString s: String) -> Date? {
        Self.wallFormatter.date(from: s).map(date(fromWallClock:))
    }

    /// 時刻 → DVR 當地時間字串 "yyyy-MM-dd HH:mm:ss"
    public func localString(from date: Date) -> String {
        Self.wallFormatter.string(from: wallClock(from: date))
    }

    /// DVR 當地日期 "yyyy-MM-dd" → 該日 00:00 的時刻
    public func startOfDay(fromLocalDate s: String) -> Date? {
        Self.dayFormatter.date(from: String(s.prefix(10))).map(date(fromWallClock:))
    }

    /// 指定時刻所在的 DVR 當地日期的 00:00
    public func startOfDay(for date: Date) -> Date {
        let w = wallClock(from: date).timeIntervalSince1970
        return self.date(fromWallClock: Date(timeIntervalSince1970: (w / 86400).rounded(.down) * 86400))
    }

    /// 日曆（時區固定為該日 DVR 的時差；跨日、星期、顯示用）
    public func calendar(for date: Date) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone(for: date)
        return cal
    }

    private static let wallFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return f
    }()

    private static let dayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        return f
    }()

    // MARK: - 日期計算（不經 Calendar，純整數）

    /// 某年轉換日的當地時間（自 1970-01-01 00:00 起的秒數）
    static func transitionWall(_ r: Rule, year: Int64) -> Int64 {
        let jan1 = days(fromCivil: year, 1, 1)
        let leap = isLeap(year)
        let dayIndex: Int64
        switch r.day {
        case .julianNoLeap(let n):
            dayIndex = jan1 + Int64(n - 1) + (leap && n >= 60 ? 1 : 0)
        case .zeroBased(let n):
            dayIndex = jan1 + Int64(n)
        case .monthWeekDay(let m, let w, let wd):
            let first = days(fromCivil: year, Int64(m), 1)
            let firstWeekday = Int((first % 7 + 7 + 4) % 7)   // 1970-01-01 是星期四
            var d = first + Int64((wd - firstWeekday + 7) % 7) + Int64(w - 1) * 7
            let nextMonth = m == 12 ? days(fromCivil: year + 1, 1, 1) : days(fromCivil: year, Int64(m + 1), 1)
            while d >= nextMonth { d -= 7 }   // 第 5 週＝最後一個
            dayIndex = d
        }
        return dayIndex * 86400 + Int64(r.time)
    }

    static func isLeap(_ y: Int64) -> Bool { (y % 4 == 0 && y % 100 != 0) || y % 400 == 0 }

    static func floorDiv(_ a: Int64, _ b: Int64) -> Int64 { a >= 0 ? a / b : -((-a + b - 1) / b) }

    /// 1970-01-01 起的日數（Howard Hinnant 的 days_from_civil）
    static func days(fromCivil y0: Int64, _ m: Int64, _ d: Int64) -> Int64 {
        let y = m <= 2 ? y0 - 1 : y0
        let era = floorDiv(y, 400)
        let yoe = y - era * 400
        let doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1
        let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
        return era * 146097 + doe - 719468
    }

    static func civil(fromDays z0: Int64) -> (year: Int64, month: Int64, day: Int64) {
        let z = z0 + 719468
        let era = floorDiv(z, 146097)
        let doe = z - era * 146097
        let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365
        let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
        let mp = (5 * doy + 2) / 153
        let d = doy - (153 * mp + 2) / 5 + 1
        let m = mp < 10 ? mp + 3 : mp - 9
        return (yoe + era * 400 + (m <= 2 ? 1 : 0), m, d)
    }
}
