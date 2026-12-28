import SwiftUI
import UIKit

/// 選時、分、秒的滾輪，操作和「時鐘」App 的計時器一樣。上面可以換日期，按「前往」才跳過去。
/// 只在打開時讀一次目前的播放時間；播放中回放畫面每秒重算好幾次，跟著更新會打斷正在轉的滾輪
struct TimeWheels: View, Equatable {
    let timeZone: TimeZone
    let onGo: (Date) -> Void
    /// 從月曆切過來時，可以回到月曆
    var onBack: (() -> Void)?

    /// 選的日期（DVR 時區的 0 點）
    @State private var day: Date
    @State private var hms: [Int]

    init(day: Date, start: Date, timeZone: TimeZone, onBack: (() -> Void)? = nil, onGo: @escaping (Date) -> Void) {
        self.timeZone = timeZone
        self.onGo = onGo
        self.onBack = onBack
        let c = Self.calendar(timeZone).dateComponents([.hour, .minute, .second], from: start)
        _day = State(initialValue: day)
        _hms = State(initialValue: [c.hour ?? 0, c.minute ?? 0, c.second ?? 0])
    }

    nonisolated static func == (a: Self, b: Self) -> Bool { a.timeZone == b.timeZone }

    var body: some View {
        VStack(spacing: 4) {
            HStack(spacing: 0) {
                step(-1, "前一天", "chevron.left")
                Spacer(minLength: 0)
                dayTitle
                Spacer(minLength: 0)
                step(1, "後一天", "chevron.right", enabled: !isToday)
            }
            HMSPicker(hms: $hms)
                .frame(width: 280, height: 170)
            Button { if let target { onGo(target) } } label: {
                Text(reachable ? "前往 \(target.map { $0.formatted(.dateTime.hour().minute().second().inTimeZone(timeZone)) } ?? "")" : "還沒到這個時間")
                    .monospacedDigit()
                    .foregroundStyle(reachable ? Color.white : Color.secondary)
                    .frame(maxWidth: .infinity, minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .tint(.accentColor)
            .buttonBorderShape(.capsule)
            .disabled(!reachable)
        }
        .frame(width: 280)
        .padding(12)
    }

    @ViewBuilder private var dayTitle: some View {
        let text = day.formatted(.dateTime.month().day().weekday().inTimeZone(timeZone))
        if let onBack {
            Button(action: onBack) {
                Label(text, systemImage: "calendar").foregroundStyle(Color.accentColor).frame(minHeight: 44).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint("回到月曆")
        } else {
            Text(text).font(.headline).foregroundStyle(Color.primary)   // 全畫面的控制項是白字，彈出框是淺色底
        }
    }

    private func step(_ n: Int, _ title: String, _ icon: String, enabled: Bool = true) -> some View {
        Button {
            let c = Self.calendar(timeZone)
            if let d = c.date(byAdding: .day, value: n, to: day) { day = c.startOfDay(for: d) }
        } label: {
            Image(systemName: icon)
                .foregroundStyle(enabled ? Color.accentColor : Color(.tertiaryLabel))
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .accessibilityLabel(title)
    }

    private var target: Date? {
        Self.calendar(timeZone).date(bySettingHour: hms[0], minute: hms[1], second: hms[2], of: day)
    }

    private var reachable: Bool { target.map { $0 <= Date() } ?? false }
    private var isToday: Bool { Self.calendar(timeZone).isDate(day, inSameDayAs: Date()) }

    private static func calendar(_ zone: TimeZone) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = zone
        return c
    }
}

private extension Date.FormatStyle {
    func inTimeZone(_ z: TimeZone) -> Self { var s = self; s.timeZone = z; return s }
}

/// 系統的滾輪（UIPickerView）：三欄共用一條選取底色，單位固定在數字右邊。SwiftUI 的滾輪會變成三塊分開的底色
private struct HMSPicker: UIViewRepresentable {
    @Binding var hms: [Int]

    static let counts = [24, 60, 60]
    static let units = ["時", "分", "秒"]
    static let spoken = ["點", "分", "秒"]
    /// 重複幾圈，停下來就移回中間那圈，看起來可以一直轉。圈數太多旁白會讀不完
    static let loops = 5

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIPickerView {
        let v = UnitPicker()
        v.dataSource = context.coordinator
        v.delegate = context.coordinator
        for (i, n) in Self.counts.enumerated() { v.selectRow(n * (Self.loops / 2) + hms[i], inComponent: i, animated: false) }
        return v
    }

    func updateUIView(_ v: UIPickerView, context: Context) { context.coordinator.parent = self }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIPickerView, context: Context) -> CGSize? {
        CGSize(width: proposal.width ?? 280, height: proposal.height ?? 170)
    }

    final class Coordinator: NSObject, UIPickerViewDataSource, UIPickerViewDelegate {
        var parent: HMSPicker
        init(_ p: HMSPicker) { parent = p }

        func numberOfComponents(in v: UIPickerView) -> Int { counts.count }
        func pickerView(_ v: UIPickerView, numberOfRowsInComponent c: Int) -> Int { counts[c] * HMSPicker.loops }
        func pickerView(_ v: UIPickerView, rowHeightForComponent c: Int) -> CGFloat { 34 }
        func pickerView(_ v: UIPickerView, widthForComponent c: Int) -> CGFloat { (v.bounds.width - 30) / 3 }

        func pickerView(_ v: UIPickerView, viewForRow row: Int, forComponent c: Int, reusing view: UIView?) -> UIView {
            let l = view as? UILabel ?? UILabel()
            l.font = .monospacedDigitSystemFont(ofSize: 23, weight: .regular)
            l.textColor = .label
            l.textAlignment = .center
            l.text = "\(row % counts[c])"
            l.accessibilityLabel = "\(row % counts[c])\(HMSPicker.spoken[c])"
            return l
        }

        func pickerView(_ v: UIPickerView, didSelectRow row: Int, inComponent c: Int) {
            let n = counts[c], value = row % n
            v.selectRow(n * (HMSPicker.loops / 2) + value, inComponent: c, animated: false)
            parent.hms[c] = value
        }

        private var counts: [Int] { HMSPicker.counts }
    }

    /// 單位文字不跟著滾
    final class UnitPicker: UIPickerView {
        private lazy var labels = HMSPicker.units.map { t in
            let l = UILabel()
            l.text = t
            l.font = .systemFont(ofSize: 17, weight: .semibold)
            l.textColor = .label
            l.isAccessibilityElement = false
            l.sizeToFit()
            addSubview(l)
            return l
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            let w = rowSize(forComponent: 0).width, gap: CGFloat = 5
            let left = (bounds.width - w * 3 - gap * 2) / 2
            for (i, l) in labels.enumerated() {
                l.center = CGPoint(x: left + (w + gap) * CGFloat(i) + w / 2 + 28, y: bounds.midY)
            }
        }
    }
}
