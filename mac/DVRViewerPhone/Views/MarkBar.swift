import SwiftUI

/// 標示下載段落（與 Mac 版的 I／O 標記相同）：按一下把起點或終點設在時間軸紅線的位置
struct MarkBar: View {
    let markIn: Date?
    let markOut: Date?
    let timeZone: TimeZone
    let onIn: () -> Void
    let onOut: () -> Void
    let onJump: (Date) -> Void
    let onDownload: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            edge("起點", markIn, key: "i", action: onIn)
            Image(systemName: "arrow.right").font(.caption).accessibilityHidden(true)
            edge("終點", markOut, key: "o", action: onOut)
            Spacer(minLength: 0)
            Button(action: onDownload) {
                Label(length ?? "下載", systemImage: "square.and.arrow.down")
                    .font(.subheadline.monospacedDigit().weight(.semibold))
                    .lineLimit(1).minimumScaleFactor(0.6)
                    .frame(minHeight: 32)
            }
            .buttonStyle(.borderedProminent)
            .buttonBorderShape(.capsule)
            .disabled(length == nil)
            .accessibilityLabel(length.map { "下載標示的段落，長度 \($0)" } ?? "下載標示的段落")
            Button(action: onClose) {
                Image(systemName: "xmark").font(.subheadline.weight(.semibold))
                    .frame(width: 36, height: 44).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("清除標示")
        }
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)   // 一列要放得下起點、終點與下載
    }

    private var length: String? {
        guard let markIn, let markOut else { return nil }
        return DownloadItem.durationText(markOut.timeIntervalSince(markIn))
    }

    private func edge(_ name: String, _ time: Date?, key: KeyEquivalent, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 0) {
                Text(time == nil ? "設為" : name).font(.caption2)
                Group {
                    if let time {
                        Text(time, format: .dateTime.hour().minute().second().inZone(timeZone))
                    } else {
                        Text(name)
                    }
                }
                .font(.footnote.monospacedDigit().weight(.semibold))
            }
            .lineLimit(1).minimumScaleFactor(0.6)
            .frame(minWidth: 64, minHeight: 40)
            .padding(.horizontal, 6)
            .background(TimelineStyle.markColor.opacity(time == nil ? 0.45 : 0.22), in: .rect(cornerRadius: 10))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .keyboardShortcut(key, modifiers: [])   // 與 Mac 版相同
        .contextMenu {
            if let time { Button { onJump(time) } label: { Label("跳到\(name)", systemImage: "arrow.right.to.line") } }
        }
        .accessibilityLabel(time == nil ? "設為\(name)" : "\(name) \(time!.formatted(.dateTime.hour().minute().second().inZone(timeZone)))")
        .accessibilityHint("把\(name)設在目前播放的位置")
    }
}
