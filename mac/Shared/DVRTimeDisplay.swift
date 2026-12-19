import DVRKit
import Foundation

extension Date.FormatStyle {
    /// 指定顯示的時區（回放、事件、下載以 DVR 的時區顯示）
    func inZone(_ tz: TimeZone) -> Date.FormatStyle {
        var s = self
        s.timeZone = tz
        return s
    }
}

extension DVRTimeZone {
    /// 換時區時保留「日曆上的日期」：例如原本選 12/19，換成另一台 DVR 的時區後仍是那台 DVR 的 12/19
    func sameCalendarDay(as day: Date, from old: DVRTimeZone) -> Date {
        startOfDay(fromLocalDate: old.localString(from: day)) ?? startOfDay(for: day)
    }

    /// DVR 當地的「今天」00:00
    var today: Date { startOfDay(for: Date()) }

    /// 以 DVR 日期加減天數（夏令時間轉換日也落在 00:00）
    func day(_ day: Date, adding n: Int) -> Date {
        startOfDay(for: startOfDay(for: day).addingTimeInterval(Double(n) * 86400 + 12 * 3600))
    }

    /// 兩個時刻是否在 DVR 當地的同一天
    func isSameDay(_ a: Date, _ b: Date) -> Bool { startOfDay(for: a) == startOfDay(for: b) }
}
