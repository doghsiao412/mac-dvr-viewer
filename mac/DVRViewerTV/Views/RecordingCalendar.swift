import DVRKit
import SwiftUI

/// 選回看日期的月曆：只有有錄影的日期可以選。tvOS 沒有系統的日期選擇器，所以自己畫
struct RecordingCalendar: View {
    let zone: DVRTimeZone
    /// 目前正在看的日期（DVR 當地 00:00）
    let selected: Date
    /// 讀取有錄影的日期（各為 DVR 當地 00:00）
    var load: () async throws -> [Date]
    var onInput: () -> Void
    var onSelect: (Date) -> Void

    private enum Item: Hashable { case previous, next, day(Date) }

    @State private var month: Date
    @State private var recorded: Set<Date>?
    @State private var failure: String?
    @FocusState private var focus: Item?

    init(zone: DVRTimeZone, selected: Date, load: @escaping () async throws -> [Date], onInput: @escaping () -> Void, onSelect: @escaping (Date) -> Void) {
        self.zone = zone
        self.selected = selected
        self.load = load
        self.onInput = onInput
        self.onSelect = onSelect
        _month = State(initialValue: Self.monthStart(selected, zone))
    }

    private static let cell = CGSize(width: 116, height: 82), gap: CGFloat = 12

    private static func monthStart(_ d: Date, _ zone: DVRTimeZone) -> Date {
        let c = zone.calendar(for: d)
        return zone.startOfDay(for: zone.day(d, adding: 1 - c.component(.day, from: d)))
    }

    /// 六週，月份以外的位置為 nil
    private var days: [Date?] {
        let c = zone.calendar(for: month.addingTimeInterval(12 * 3600))
        let noon = month.addingTimeInterval(12 * 3600)
        let leading = c.component(.weekday, from: noon) - 1
        let count = c.range(of: .day, in: .month, for: noon)?.count ?? 31
        return (0..<42).map { (leading..<leading + count).contains($0) ? zone.day(month, adding: $0 - leading) : nil }
    }

    private func shifted(_ n: Int) -> Date {
        // 上個月：退到前一天再取月初；下個月：跳過 31 天後取月初
        Self.monthStart(zone.day(month, adding: n < 0 ? -1 : 31).addingTimeInterval(12 * 3600), zone)
    }

    private func hasRecordings(beyond n: Int) -> Bool {
        guard let recorded else { return false }
        return n < 0 ? recorded.contains { $0 < month } : recorded.contains { $0 >= shifted(1) }
    }

    var body: some View {
        VStack(spacing: 24) {
            HStack {
                arrow("上個月", "chevron.left", -1, .previous)
                Spacer()
                Text(month.addingTimeInterval(12 * 3600), format: .dateTime.year().month().inZone(zone.timeZone(for: month)))
                    .font(.system(size: 40, weight: .semibold))
                Spacer()
                arrow("下個月", "chevron.right", 1, .next)
            }
            .focusSection()
            grid
                .overlay {
                    if let failure { Label(failure, systemImage: "exclamationmark.triangle").padding(30).background(.black.opacity(0.8), in: .rect(cornerRadius: 24)) }
                    else if recorded == nil { ProgressView() }
                }
            Text(failure == nil ? "暗色的日期沒有錄影。按返回鍵取消" : "按返回鍵關閉").font(.system(size: 24)).foregroundStyle(.secondary)
        }
        .frame(width: Self.cell.width * 7 + Self.gap * 6)
        .padding(48)
        .background(Color(white: 0.11).opacity(0.97), in: .rect(cornerRadius: 40))
        .foregroundStyle(.white)
        .onChange(of: focus) { _, _ in onInput() }
        .task {
            do {
                let d = try await load()
                guard !Task.isCancelled else { return }
                if d.isEmpty { failure = "這支攝影機沒有錄影"; return }
                recorded = Set(d)
                // 等日期變成可以選，再停在目前的日期；那天沒有錄影就停在最接近的
                let near = d.min { abs($0.timeIntervalSince(selected)) < abs($1.timeIntervalSince(selected)) } ?? selected
                month = Self.monthStart(near.addingTimeInterval(12 * 3600), zone)
                try? await Task.sleep(for: .milliseconds(50))
                focus = .day(near)
            } catch {
                if !Task.isCancelled { failure = "無法讀取錄影日期" }
            }
        }
    }

    private var grid: some View {
        VStack(spacing: Self.gap) {
            HStack(spacing: Self.gap) {
                ForEach(["日", "一", "二", "三", "四", "五", "六"], id: \.self) {
                    Text($0).font(.system(size: 24)).foregroundStyle(.secondary).frame(width: Self.cell.width)
                }
            }
            let list = days
            ForEach(0..<6, id: \.self) { row in
                HStack(spacing: Self.gap) {
                    ForEach(0..<7, id: \.self) { col in
                        if let d = list[row * 7 + col] { dayButton(d) } else { Color.clear.frame(width: Self.cell.width, height: Self.cell.height) }
                    }
                }
            }
        }
        .focusSection()
    }

    private func dayButton(_ d: Date) -> some View {
        let noon = d.addingTimeInterval(12 * 3600)
        let available = recorded?.contains(d) == true
        return Button { onSelect(d) } label: {
            Text("\(zone.calendar(for: noon).component(.day, from: noon))").font(.system(size: 34, weight: available ? .semibold : .regular).monospacedDigit())
                .frame(width: Self.cell.width, height: Self.cell.height)
        }
        .buttonStyle(CellStyle(marked: d == selected, available: available))
        .focusEffectDisabled()
        .focused($focus, equals: .day(d))
        .disabled(!available)
        .accessibilityLabel(Text(noon, format: .dateTime.month().day().weekday().inZone(zone.timeZone(for: noon))))
    }

    private func arrow(_ title: String, _ symbol: String, _ n: Int, _ item: Item) -> some View {
        Button { onInput(); month = shifted(n) } label: {
            Image(systemName: symbol).font(.system(size: 32, weight: .semibold)).frame(width: Self.cell.width, height: 66)
        }
        .buttonStyle(CellStyle(marked: false, available: hasRecordings(beyond: n)))
        .focusEffectDisabled()
        .focused($focus, equals: item)
        .disabled(!hasRecordings(beyond: n))
        .accessibilityLabel(title)
    }

    private struct CellStyle: ButtonStyle {
        let marked: Bool
        let available: Bool
        @Environment(\.isFocused) private var focused

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .foregroundStyle(focused ? .black : available ? .white : .white.opacity(0.25))
                .background(focused ? Color.white : marked ? Color.blue : available ? Color.white.opacity(0.12) : .clear, in: .rect(cornerRadius: 18))
                .scaleEffect(configuration.isPressed ? 0.95 : focused ? 1.08 : 1)
                .animation(.easeOut(duration: 0.12), value: focused)
        }
    }
}
