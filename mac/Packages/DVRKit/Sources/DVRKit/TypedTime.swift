import Foundation

/// 手動輸入的回放時間，精細到秒。可以只打時間（用目前看的那一天），也可以連日期一起打：
/// `14:05:30`、`140530`、`下午2:05:30`、`12/25 14:05:30`、`2026-12-25 14:05`、`20261225140530`。
/// 只打日期時從那天 00:00 開始。看不懂、日期不存在或時間還沒到時回報失敗，不猜。
public enum TypedTime {
    public enum Failure: Error, Equatable, CustomStringConvertible {
        case notUnderstood, notRecordedYet

        public var description: String {
            switch self {
            case .notUnderstood: "看不懂這個時間，請輸入例如 14:05:30 或 12/25 14:05:30"
            case .notRecordedYet: "這個時間還沒到"
            }
        }
    }

    /// day：目前看的那一天。zone：DVR 的時區（輸入的是錄影畫面上的時間）。latest：現在
    public static func parse(_ text: String, day: Date, zone: DVRTimeZone, latest: Date = Date()) throws(Failure) -> Date {
        var s = (text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text).lowercased()
        // 上午／下午
        var pm: Bool?
        for (word, value) in [("上午", false), ("下午", true), ("am", false), ("pm", true)] where s.contains(word) {
            guard pm == nil else { throw .notUnderstood }
            pm = value
            s = s.replacingOccurrences(of: word, with: " ")
        }
        s = s.replacing(/[年月]/, with: "/").replacing(/[日號]/, with: " ")
            .replacing(/[時點分]/, with: ":").replacing("秒", with: " ")
            .replacing(/(\d)t(\d)/) { "\($0.1) \($0.2)" }
            .replacing(/\s*([:\/\-.])\s*/) { String($0.1) }   // 「12 : 05」這類多打的空白
        var parts = s.split(whereSeparator: \.isWhitespace).map { part in
            String(part).replacing(/^[:\/\-.]+|[:\/\-.]+$/, with: "")
        }.filter { !$0.isEmpty }
        guard !parts.isEmpty, parts.allSatisfy({ $0.wholeMatch(of: /[0-9:\/\-.]+/) != nil }) else { throw .notUnderstood }

        // 全部用空白隔開：「2026 12 25 14 05 30」「14 05 30」
        if parts.count >= 3, parts.allSatisfy({ $0.count <= 4 && $0.allSatisfy(\.isNumber) }) {
            switch parts.count {
            case 3: parts = [parts.joined(separator: ":")]
            case 5, 6: parts = [parts[0..<3].joined(separator: "/"), parts[3...].joined(separator: ":")]
            default: throw .notUnderstood
            }
        }

        var date: [Int]?, time: [Int]?
        func numbers(_ p: some StringProtocol, _ separators: String) -> [Int]? {
            let n = p.split(omittingEmptySubsequences: false) { separators.contains($0) }.map { Int($0) }
            return n.contains(nil) ? nil : n.compactMap { $0 }
        }
        /// 每兩位一組（第一組可以只有一位）
        func pairs(_ p: String) -> [Int] {
            var rest = Substring(p.count % 2 == 0 ? p : "0" + p), out: [Int] = []
            while !rest.isEmpty { out.append(Int(rest.prefix(2)) ?? 0); rest = rest.dropFirst(2) }
            return out
        }
        for p in parts {
            if p.contains(":") {
                guard time == nil, let n = numbers(p, ":"), (2...3).contains(n.count) else { throw .notUnderstood }
                time = n
            } else if p.contains(where: { "/-.".contains($0) }) {
                guard date == nil, let n = numbers(p, "/-."), (2...3).contains(n.count) else { throw .notUnderstood }
                date = n
            } else {
                switch p.count {
                case 14 where date == nil && time == nil, 12 where date == nil && time == nil:
                    date = [Int(p.prefix(4))!] + pairs(String(p.dropFirst(4).prefix(4)))
                    time = pairs(String(p.dropFirst(8)))
                case 8 where date == nil: date = [Int(p.prefix(4))!] + pairs(String(p.dropFirst(4)))
                case 3...6 where time == nil: time = pairs(p)
                case 1...2 where time == nil && pm != nil: time = [Int(p)!, 0]   // 「下午3點」
                default: throw .notUnderstood
                }
            }
        }

        // 時間
        var h = 0, m = 0, sec = 0
        if let time { h = time[0]; m = time[1]; sec = time.count > 2 ? time[2] : 0 } else if pm != nil { throw .notUnderstood }
        if let pm {
            guard (1...12).contains(h) || (pm && (13...23).contains(h)) else { throw .notUnderstood }
            if h <= 12 { h = h % 12 + (pm ? 12 : 0) }
        }
        guard (0...23).contains(h), (0...59).contains(m), (0...59).contains(sec) else { throw .notUnderstood }

        // 日期：以 DVR 當地的日曆計算（掛鐘時間當成 UTC）
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        func resolve(_ y: Int, _ mo: Int, _ d: Int) -> Date? {
            var c = DateComponents(year: y, month: mo, day: d, hour: h, minute: m, second: sec)
            c.calendar = cal
            guard c.isValidDate, let wall = cal.date(from: c) else { return nil }
            return zone.date(fromWallClock: wall)
        }
        let base = cal.dateComponents([.year, .month, .day], from: zone.wallClock(from: day))
        let result: Date?
        if let date, date.count == 3 {
            // 兩位數是西元後兩碼，三位數是民國年
            let y = date[0] < 100 ? date[0] + 2000 : date[0] < 1000 ? date[0] + 1911 : date[0]
            result = resolve(y, date[1], date[2])
        } else if let date {
            // 沒打年份：目前看的那一年；還沒到就是前一年
            let r = resolve(base.year!, date[0], date[1])
            if let r, r <= latest { result = r } else { result = resolve(base.year! - 1, date[0], date[1]) ?? r }
        } else {
            result = resolve(base.year!, base.month!, base.day!)
        }
        guard let result else { throw .notUnderstood }
        guard result <= latest else { throw .notRecordedYet }
        return result
    }
}
