import DVRKit
import SwiftUI

/// 多畫面同時回放的一格要顯示的東西（不含影像與載入狀態，那些由格子自己觀察）
struct SplitTile: Equatable {
    let ref: CameraRef
    let name: String
    let gap: PlaybackGap?
}

/// 某支攝影機現在沒有影像可放的原因
enum PlaybackGap: Equatable {
    case offline, noRecording

    var text: String {
        switch self {
        case .offline: "DVR 連線中…"
        case .noRecording: "這個時間沒有錄影"
        }
    }
}

/// 多畫面同時回放：幾支攝影機共用一條時間軸。點一下選取（藍框），點兩下放大，長按可移除
struct SplitPlayback: View {
    let tiles: [SplitTile]
    let subs: [PlaybackController]
    let selected: CameraRef
    /// 每列幾格
    let rows: (CGSize) -> [Int]
    let onTap: (CameraRef) -> Void
    let onEnlarge: (CameraRef) -> Void
    let onRemove: (CameraRef) -> Void

    static let spacing: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            let frames = AutoGrid.frames(rows: rows(geo.size), in: geo.size, spacing: Self.spacing)
            ForEach(Array(tiles.enumerated()), id: \.element.ref) { i, tile in
                if frames.indices.contains(i), subs.indices.contains(i) {
                    SplitCell(tile: tile, sub: subs[i], selected: tile.ref == selected,
                              onTap: { onTap(tile.ref) }, onEnlarge: { onEnlarge(tile.ref) }, onRemove: { onRemove(tile.ref) })
                        .equatable()
                        .frame(width: frames[i].width, height: frames[i].height)
                        .position(x: frames[i].midX, y: frames[i].midY)
                }
            }
        }
    }

    /// 直放：放得下就一列一支，放不下才兩支一列（差一點點時整體縮小，不改成小格）
    static func portraitRows(_ n: Int, in size: CGSize) -> [Int] {
        AutoGrid.stacked(count: n, width: size.width, height: size.height / 0.88, spacing: spacing)
            ?? AutoGrid.rows(count: n, in: size, spacing: spacing)
    }

    /// 這樣排實際用到的高度
    static func height(rows: [Int], in size: CGSize) -> CGFloat {
        let f = AutoGrid.frames(rows: rows, in: size, spacing: spacing)
        return (f.last?.maxY ?? 0) - (f.first?.minY ?? 0)
    }
}

/// 一格。獨立成 Equatable 的 View：播放時回放畫面每秒重算好幾次，長按選單跟著重建會取消正在點的項目
private struct SplitCell: View, Equatable {
    let tile: SplitTile
    let sub: PlaybackController
    let selected: Bool
    let onTap: () -> Void
    let onEnlarge: () -> Void
    let onRemove: () -> Void

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.tile == b.tile && a.sub === b.sub && a.selected == b.selected
    }

    var body: some View {
        picture
            .contentShape(.rect(cornerRadius: 8))
            .onTapGesture(count: 2, perform: onEnlarge)
            .onTapGesture(perform: onTap)
            .contextMenu {
                Button(action: onEnlarge) { Label("放大這個畫面", systemImage: "arrow.up.left.and.arrow.down.right") }
                Button(role: .destructive, action: onRemove) { Label("從回放移除", systemImage: "minus.circle") }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(tile.name)
            .accessibilityValue(tile.gap?.text ?? "")
            .accessibilityAddTraits(traits)
            .accessibilityAction(.default, onTap)
            .accessibilityAction(named: "放大這個畫面", onEnlarge)
            .accessibilityAction(named: "從回放移除", onRemove)
    }

    private var traits: AccessibilityTraits { selected ? [.isButton, .isSelected] : .isButton }

    private var picture: some View {
        ZStack(alignment: .bottomLeading) {
            VideoSurface(renderer: sub.renderer)
            PlaybackTileStatus(gap: tile.gap, phase: sub.phase)
            Text(tile.name)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .videoLabelStyle()
                .padding(4)
        }
        .background(.black)
        .clipShape(.rect(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8).strokeBorder(selected ? Color.accentColor : Color.clear, lineWidth: 3)
        }
    }
}

/// 影像上的狀態：沒有錄影時蓋掉前一個時間留下的畫面，免得誤會
struct PlaybackTileStatus: View {
    let gap: PlaybackGap?
    let phase: PlaybackController.Phase

    var body: some View {
        ZStack {
            if let gap {
                Color.black
                text(gap.text, gap == .offline ? "wifi.exclamationmark" : "film.stack")
            } else {
                switch phase {
                case .idle, .loading: ProgressView().tint(.white)
                case .failed: text("無法播放", "exclamationmark.triangle")
                case .ended: text("播放結束", "checkmark.circle")
                case .playing, .paused: EmptyView()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }

    private func text(_ s: String, _ symbol: String) -> some View {
        Label(s, systemImage: symbol)
            .font(.caption)
            .foregroundStyle(.white.opacity(0.85))
            .multilineTextAlignment(.center)
            .padding(4)
    }
}

/// 選擇要一起回放的攝影機，按「完成」才套用
struct PlaybackCamerasSheet: View, Equatable {
    let onDone: ([CameraRef]) -> Void
    @Environment(PhoneStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var cameras: [CameraRef]

    init(cameras: [CameraRef], onDone: @escaping ([CameraRef]) -> Void) {
        self.onDone = onDone
        _cameras = State(initialValue: cameras)
    }

    nonisolated static func == (a: Self, b: Self) -> Bool { true }   // 打開後只看自己的狀態，不跟著播放更新

    private var limit: Int { MultiPlaybackController.maxTiles }

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.devices) { dev in
                    Section {
                        if dev.channels.isEmpty {
                            Text(dev.status == .online ? "沒有頻道" : dev.status.text).foregroundStyle(.secondary)
                        }
                        ForEach(dev.videoChannels, id: \.id) { row(dev, $0) }
                    } header: {
                        Text(dev.config.name)
                    } footer: {
                        if dev.id == store.devices.last?.id { Text("已選 \(cameras.count) 支，最多 \(limit) 支。數字是排列的順序。") }
                    }
                }
            }
            .navigationTitle("同時回放")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { onDone(cameras); dismiss() }.disabled(cameras.isEmpty)
                }
            }
        }
    }

    private func row(_ dev: DeviceModel, _ ch: DVRChannel) -> some View {
        let ref = CameraRef(deviceID: dev.id, channelID: ch.id)
        let position = cameras.firstIndex(of: ref)
        return Button {
            if position != nil { cameras.removeAll { $0 == ref } } else { cameras.append(ref) }
        } label: {
            HStack {
                Text(dev.displayName(ch.id))
                Spacer()
                Image(systemName: position.map { "\($0 + 1).circle.fill" } ?? "circle")
                    .foregroundStyle(position != nil ? Color.accentColor : .secondary)
                    .imageScale(.large)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(position == nil && cameras.count >= limit)
        .accessibilityValue(position.map { "第 \($0 + 1) 格" } ?? "")
        .accessibilityAddTraits(position != nil ? .isSelected : [])
    }
}
