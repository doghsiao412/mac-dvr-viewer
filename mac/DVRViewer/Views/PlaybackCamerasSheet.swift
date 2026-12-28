import DVRKit
import SwiftUI

/// 選擇要一起回放的攝影機：依 DVR 分組，數字是排列的順序。
///
/// 播放時回放畫面每秒重算好幾次：清單跟著重建的話，點了會沒反應。內容只在打開時帶入一次，所以一律視為相同。
struct PlaybackCamerasSheet: View, Equatable {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var cameras: [CameraRef]
    let onDone: ([CameraRef]) -> Void

    nonisolated static func == (_: Self, _: Self) -> Bool { true }

    private var full: Bool { cameras.count >= AppStore.maxPlayback }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("選擇要回放的攝影機").font(.headline).padding([.horizontal, .top], 16)
            Text("所有畫面播放同一時間，依數量自動排列，最多 \(AppStore.maxPlayback) 支。").font(.callout).foregroundStyle(.secondary)
                .padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 8)
            List {
                ForEach(store.devices) { dev in
                    Section(dev.config.name) {
                        if dev.videoChannels.isEmpty {
                            Text(dev.status == .online ? "沒有攝影機" : dev.status.text).foregroundStyle(.secondary)
                        }
                        ForEach(dev.videoChannels) { row(dev, $0) }
                    }
                }
            }
            .listStyle(.inset)
            HStack {
                Text("已選 \(cameras.count) 支").monospacedDigit().foregroundStyle(.secondary)
                Button("全部取消") { cameras = [] }
                    .buttonStyle(.link)
                    .disabled(cameras.isEmpty)
                Spacer()
                Button("取消", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("完成") { onDone(cameras); dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .disabled(cameras.isEmpty)
            }
            .controlSize(.large)
            .padding(16)
        }
        .frame(width: 420, height: 520)
    }

    private func row(_ dev: DeviceModel, _ ch: DVRChannel) -> some View {
        let ref = CameraRef(deviceID: dev.id, channelID: ch.id)
        let n = cameras.firstIndex(of: ref)
        return Button { toggle(ref) } label: {
            HStack(spacing: 10) {
                Image(systemName: n.map { "\($0 + 1).circle.fill" } ?? "circle")
                    .font(.title2)
                    .foregroundStyle(n == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.accentColor))
                Text(dev.displayName(ch.id))
                Spacer()
                if !dev.isOnline(ch.id) { Text("離線").font(.caption).foregroundStyle(.secondary) }
            }
            .padding(.vertical, 3)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(n == nil && full)
        .accessibilityValue(n.map { "已選，第 \($0 + 1) 支" } ?? "未選")
    }

    private func toggle(_ ref: CameraRef) {
        if let i = cameras.firstIndex(of: ref) { cameras.remove(at: i) } else if !full { cameras.append(ref) }
    }
}
