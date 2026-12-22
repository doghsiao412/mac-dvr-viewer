import Foundation

/// 把說的話（或打的字）變成回放的時段，例如「三點五分到三點八分」「剛剛那三十秒」「從這裡往後兩分鐘」。
///
/// 以目前播放的位置為準：沒說上午或下午時，選最短、離目前位置最近的那一段。
/// 只處理目前這一天（結束時間可以跨過午夜）；聽不懂就回報失敗，不猜。
/// 語音辨識的寫法不固定，都要認得：`3:05`、`3.5分`（三點五分）、`9.48分30秒`、`10:10 10秒`、`八分`。
public enum SpokenRange {
    public struct Match: Sendable, Equatable {
        public let start: Date
        /// 只說了一個時間（「三點五分」）時為 nil
        public let end: Date?
    }

    public enum Failure: Error, Equatable, CustomStringConvertible {
        case notUnderstood, otherDay, notRecordedYet, tooLong

        public var description: String {
            switch self {
            case .notUnderstood: return "聽不懂這個時段"
            case .otherDay: return "只能指定目前這一天，要看別天請先換日期"
            case .notRecordedYet: return "這個時間還沒錄到"
            case .tooLong: return "時段超過 6 小時，請分段下載"
            }
        }
    }

    static let maxLength: TimeInterval = 6 * 3600

    /// now：目前播放的位置。latest：錄影最晚到什麼時候（現在）
    public static func parse(_ text: String, now: Date, timeZone: TimeZone, latest: Date = Date()) throws(Failure) -> Match {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = timeZone
        var s = normalize(text)
        if s.contains("今天") || s.contains("今日") {
            guard cal.isDate(now, inSameDayAs: latest) else { throw .otherDay }
            s = s.replacing(/今[天日]/, with: "")
        }
        if s.contains(/[昨前明後]天|昨晚|星期|禮拜|[上下]週|月|\d[號日]/) { throw .otherDay }
        s = s.replacing(/^開始(下載|抓|存|錄)/, with: "")   // 「開始下載…」的開始不是時間
        s = s.replacing(/麻煩|幫我|幫忙|請|我想要?|我要|下載|擷取|標示|標記|抓取?|儲存|存|剪|選|這一?段|那一?段|段落|時段|影片|錄影|畫面|大概|大約|一下|1下|給我|的/, with: "")
        guard !s.isEmpty else { throw .notUnderstood }

        let r = Resolver(cal: cal, now: now, latest: latest)
        let parts = s.split(separator: /到|至|~|-|–|—/, omittingEmptySubsequences: false).map(String.init)
        let candidates: [(start: Date, end: Date?)]
        switch parts.count {
        case 1: candidates = try r.single(s)
        case 2: candidates = try r.pair(parts[0], parts[1])
        default: throw .notUnderstood
        }
        let recorded = candidates.filter { $0.start < latest }
        guard let best = recorded.min(by: { a, b in
            let la = a.end?.timeIntervalSince(a.start) ?? 0, lb = b.end?.timeIntervalSince(b.start) ?? 0
            return la != lb ? la < lb : abs(a.start.timeIntervalSince(now)) < abs(b.start.timeIntervalSince(now))
        }) else { throw candidates.isEmpty ? .notUnderstood : .notRecordedYet }
        // DVR 以秒為單位：起點往前、終點往後對齊整秒
        let start = Date(timeIntervalSince1970: best.start.timeIntervalSince1970.rounded(.down))
        guard let e = best.end else { return Match(start: start, end: nil) }
        let end = Date(timeIntervalSince1970: min(e, latest).timeIntervalSince1970.rounded(.up))
        guard end > start else { throw .notUnderstood }
        guard end.timeIntervalSince(start) <= maxLength else { throw .tooLong }
        return Match(start: start, end: end)
    }

    // MARK: - 文字整理

    /// 統一寫法：全形轉半形、異體字、中文數字轉阿拉伯數字；空白只留在兩個數字之間
    static func normalize(_ text: String) -> String {
        var s = String(text.map { "，。、！？；「」…".contains($0) ? " " : $0 })
        s = s.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? s
        for (a, b) in ["裏": "裡", "里": "裡", "两": "兩", "倆": "兩", "点": "點", "钟": "鐘", "鍾": "鐘", "后": "後", "从": "從",
                       "开": "開", "时": "時", "刚": "剛", "这": "這", "现": "現", "个": "個", "间": "間", "载": "載"] {
            s = s.replacingOccurrences(of: a, with: b)
        }
        s = s.replacingOccurrences(of: "十0", with: "十")   // 「十點十分」偶爾寫成「10點十0分」
        s = s.replacing(/[零〇一二兩三四五六七八九十百]+/) { number(String($0.output)) }
        // 句點與空白只留兩個數字之間的（「9.48」「10:10 10秒」）
        var out = ""
        var gap: Character?
        for c in s {
            if c == "." || c.isWhitespace { gap = c == "." ? "." : (gap ?? " "); continue }
            if let g = gap, out.last?.isNumber == true, c.isNumber { out.append(g) }
            gap = nil
            out.append(c)
        }
        return out
    }

    /// 0–999；「零五」保留前面的 0
    private static func number(_ s: String) -> String {
        let digits: [Character: Int] = ["零": 0, "〇": 0, "一": 1, "二": 2, "兩": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9]
        guard s.contains("十") || s.contains("百") else { return s.map { "\(digits[$0] ?? 0)" }.joined() }
        var total = 0
        var cur: Int?
        for c in s {
            switch c {
            case "百": total += (cur ?? 1) * 100; cur = nil
            case "十": total += (cur ?? 1) * 10; cur = nil
            default: cur = digits[c]
            }
        }
        return (s.hasPrefix("零") ? "0" : "") + "\(total + (cur ?? 0))"
    }

    /// 整段文字都是長度才回傳秒數：「30秒」「2分鐘」「1分半鐘」「1個半小時」「半小時」
    static func duration(_ s: String) -> TimeInterval? {
        guard !s.isEmpty else { return nil }
        if let m = s.wholeMatch(of: /半個?(?:小時|鐘頭)/) { _ = m; return 1800 }
        if s.wholeMatch(of: /半分鐘?/) != nil { return 30 }
        guard let m = s.wholeMatch(of: /(?:(\d+)個?(半)?(?:小時|鐘頭)(半)?)?(?:(\d+)刻鐘)?(?:(\d+)分(半)?鐘?(半)?)?(?:(\d+)秒鐘?)?/) else { return nil }
        let o = m.output
        func n(_ x: Substring??) -> Double { (x ?? nil).flatMap { Double($0) } ?? 0 }
        var t = n(o.1) * 3600 + n(o.4) * 900 + n(o.5) * 60 + n(o.8)
        if (o.2 ?? nil) != nil || (o.3 ?? nil) != nil { t += 1800 }
        if (o.6 ?? nil) != nil || (o.7 ?? nil) != nil { t += 30 }
        return t > 0 ? t : nil
    }

    // MARK: - 時刻

    /// 說出來的時刻，可能不完整：只有幾分（「到八分」）或沒說上午下午
    struct Clock: Equatable {
        /// 從當天 0 點算起的小時（可以是 24 以上＝隔天）；沒說幾點時為空
        var hours: [Int]
        var minute: Int?
        var second: Int
    }

    /// 開頭是時刻時，回傳時刻與後面剩下的文字
    static func clock(_ s: String) -> (Clock, rest: String)? {
        guard let m = s.prefixMatch(of: /(凌晨|清晨|早晨|早上|上午|中午|下午|傍晚|晚上|半夜|夜裡)?(\d{1,2})(?:點鐘?|時|:|\.)(?:(半)|整|([13])刻|過?(\d{1,2})[分:]?\s?(?:(\d{1,2})(?:秒(?!鐘)|(?![\d分個小刻點時:.秒])))?)?/) else { return nil }
        let o = m.output
        guard let h = Int(o.2), h <= 24 else { return nil }
        var minute = 0
        if (o.3 ?? nil) != nil { minute = 30 } else if let q = (o.4 ?? nil).flatMap({ Int($0) }) { minute = q * 15 } else if let x = (o.5 ?? nil).flatMap({ Int($0) }) { minute = x }
        let second = (o.6 ?? nil).flatMap { Int($0) } ?? 0
        guard minute < 60, second < 60 else { return nil }
        return (Clock(hours: hours(h, period: o.1.map(String.init)), minute: minute, second: second), String(s[m.range.upperBound...]))
    }

    static func hours(_ h: Int, period: String?) -> [Int] {
        guard h <= 12, h > 0 else { return [h] }
        switch period {
        case "凌晨", "清晨", "早晨", "早上": return [h % 12]
        case "上午": return [h]
        case "中午": return [h >= 10 ? h : h + 12]
        case "下午", "傍晚": return [h % 12 + 12]
        case "晚上", "半夜", "夜裡":
            // 晚上 12 點、1 點可能是今天凌晨，也可能是跨過午夜
            return h == 12 || h <= 4 ? [h % 12, h % 12 + 24] : [h + 12]
        default: return [h % 12, h % 12 + 12]
        }
    }

    // MARK: - 換成日期

    private struct Resolver {
        let cal: Calendar
        let now: Date
        let latest: Date

        /// 端點：固定的時刻，或還要對照另一端才知道的時刻
        enum Point { case fixed(Date), clock(Clock) }

        func date(hour: Int, minute: Int, second: Int, dayOffset: Int = 0) -> Date? {
            var c = cal.dateComponents([.year, .month, .day], from: now)
            c.day! += hour / 24 + dayOffset
            c.hour = hour % 24; c.minute = minute; c.second = second
            return cal.date(from: c)
        }

        func point(_ raw: String) throws(Failure) -> Point {
            var s = raw
            if s.wholeMatch(of: /從?(現在|這裡|這邊|目前|此刻|這時候?|當下)(的?位置|為止)?/) != nil { return .fixed(now) }
            s = s.replacing(/^從|^由|(開始|起|為止|結束|之間|中間|左右)$/, with: "")
            if let (c, rest) = SpokenRange.clock(s) {
                guard rest.isEmpty else { throw .notUnderstood }
                return .clock(c)
            }
            // 「五分鐘前」「30秒前」
            if let m = s.wholeMatch(of: /(.+?)(?:之|以)?前/), let d = SpokenRange.duration(String(m.output.1)) { return .fixed(now - d) }
            if let m = s.wholeMatch(of: /(.+?)(?:之|以)?後/), let d = SpokenRange.duration(String(m.output.1)) { return .fixed(now + d) }
            // 沒說幾點：「五分」「五分三十秒」「四十秒」
            if let m = s.wholeMatch(of: /(\d{1,2})分(?:(\d{1,2})秒?)?/), let mi = Int(m.output.1), mi < 60 {
                let se = (m.output.2 ?? nil).flatMap { Int($0) } ?? 0
                guard se < 60 else { throw .notUnderstood }
                return .clock(Clock(hours: [], minute: mi, second: se))
            }
            if let m = s.wholeMatch(of: /(\d{1,2})秒/), let se = Int(m.output.1), se < 60 {
                return .clock(Clock(hours: [], minute: nil, second: se))
            }
            throw .notUnderstood
        }

        /// 起點可能的時間（沒說幾點時用目前播放的那個小時）
        func starts(_ p: Point) -> [Date] {
            switch p {
            case .fixed(let d): return [d]
            case .clock(let c):
                let base = cal.dateComponents([.hour, .minute], from: now)
                return (c.hours.isEmpty ? [base.hour!] : c.hours).compactMap { date(hour: $0, minute: c.minute ?? base.minute!, second: c.second) }
            }
        }

        /// 終點：起點之後最早符合的時間
        func ends(_ p: Point, after start: Date) -> [Date] {
            guard case .clock(let c) = p else {
                if case .fixed(let d) = p, d > start { return [d] }
                return []
            }
            guard !c.hours.isEmpty else {
                // 「三點五分到八分」「到四十秒」：接著起點的那個小時／那一分鐘往後找
                var want = DateComponents(second: c.second)
                want.minute = c.minute
                return cal.nextDate(after: start, matching: want, matchingPolicy: .nextTime).map { [$0] } ?? []
            }
            // 跨過午夜：同樣的時刻也試隔天
            return c.hours.flatMap { h in [0, 1].compactMap { date(hour: h, minute: c.minute ?? 0, second: c.second, dayOffset: $0) } }.filter { $0 > start }
        }

        func pair(_ a: String, _ b: String) throws(Failure) -> [(start: Date, end: Date?)] {
            let from = a.isEmpty || a == "從" ? Point.fixed(now) : try point(a)
            let to = try point(b)
            var out: [(start: Date, end: Date?)] = []
            for s in starts(from) { for e in ends(to, after: s) { out.append((s, e)) } }
            return out
        }

        func single(_ raw: String) throws(Failure) -> [(start: Date, end: Date?)] {
            let s = raw.replacing(/^從|^由/, with: "")
            if let (c, rest) = SpokenRange.clock(s) {
                let at = starts(.clock(c))
                if rest.isEmpty || rest.wholeMatch(of: /開始|起/) != nil { return at.map { ($0, nil) } }
                // 辨識漏掉「到」：「3:05 3:08」
                if let (c2, r2) = SpokenRange.clock(rest.trimmingCharacters(in: .whitespaces)), r2.isEmpty {
                    return at.flatMap { a in ends(.clock(c2), after: a).map { (a, $0) } }
                }
                guard let m = rest.wholeMatch(of: /(\D*?)((?:\d|半).*)/), let d = SpokenRange.duration(String(m.output.2)),
                      let dir = direction(String(m.output.1), bare: .forward) else { throw .notUnderstood }
                return at.map { span($0, d, dir) }
            }
            // 沒說時間：從目前位置算
            if let m = s.wholeMatch(of: /(\D*?)((?:\d+|半)[^前後]*)(前後|(?:之|以)?前|(?:之|以)?後)?/), let d = SpokenRange.duration(String(m.output.2)) {
                let words = String(m.output.1) + String((m.output.3 ?? nil) ?? "")
                guard let dir = direction(words, bare: .forward) else { throw .notUnderstood }
                return [span(now, d, dir)]
            }
            throw .notUnderstood
        }

        enum Direction { case back, forward, both }

        /// 方向的說法；有聽不懂的字就回傳 nil（寧可請使用者再說一次）
        func direction(_ raw: String, bare: Direction) -> Direction? {
            let s = raw.replacing(/往回/, with: "往前").replacing(/現在|這裡|這邊|目前|此刻|這時候?|這個?|位置|從|由|再|各|面|開始|起/, with: "")
            if s.isEmpty { return bare }
            if s.wholeMatch(of: /前後/) != nil { return .both }
            if s.wholeMatch(of: /(?:剛剛?才?|才|過去|最近|倒退|倒帶|回放|那|[往向]?(?:之|以)?前)+/) != nil { return .back }
            if s.wholeMatch(of: /(?:接下來|接著|繼續|[往向]?(?:之|以)?後|[往向]下)+/) != nil { return .forward }
            return nil
        }

        func span(_ t: Date, _ d: TimeInterval, _ dir: Direction) -> (start: Date, end: Date?) {
            switch dir {
            case .back: (t - d, t)
            case .forward: (t, t + d)
            case .both: (t - d, t + d)
            }
        }
    }
}
