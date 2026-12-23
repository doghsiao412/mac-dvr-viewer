import DVRKit
import SwiftUI

/// 監控牆的一格。
///
/// 長時間監控最怕「看起來正常、其實停住了」：斷線或沒有新畫面時，最後的影像會變暗並標示中斷多久，不會讓人誤以為是即時影像。
struct WallTile: View {
    let device: DeviceModel
    let channelID: String
    /// 格子在畫面上的寬度
    let width: CGFloat
    let active: Bool
    let showsLabel: Bool
    /// 名稱前加上 DVR（混放多台 DVR 時）
    let showsDevice: Bool
    /// 名稱離底邊多遠：最下排要避開監控牆的提示列
    let labelInset: CGFloat
    /// 過熱時改用子串流
    let reduced: Bool
    /// DVR 同時影像連線已達上限
    var onLiveLimit: () -> Void = {}

    @AppStorage(TVSettings.quality) private var quality = WallQuality.standard
    @AppStorage(TVSettings.aspect) private var aspect = VideoAspect.fit
    @State private var controller = LiveTileController()
    @State private var lostSince: Date?
    /// 已經用主串流確認過不是空頻道
    @State private var probed = false

    private var online: Bool { device.isOnline(channelID) }

    /// 沒有錄影的頻道可能沒接攝影機；子串流會送黑畫面，只有主串流分得出來，所以先用主串流確認一次
    private var needsProbe: Bool {
        guard !probed, let r = device.recorded else { return false }
        return !r.contains(channelID)
    }

    private var useMain: Bool {
        if needsProbe { return true }
        return switch quality {
        case .auto: !reduced && width >= WallQuality.mainStreamWidth
        case .high: !reduced
        case .smooth: false
        }
    }

    private struct Key: Hashable {
        let active: Bool, main: Bool
        let connection: ObjectIdentifier
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            VideoSurface(renderer: controller.renderer, aspect: aspect)
                .opacity(lostSince == nil ? 1 : 0.35)
            status.frame(maxWidth: .infinity, maxHeight: .infinity)
            if showsLabel {
                Text((showsDevice ? "\(device.config.name)・" : "") + device.displayName(channelID))
                    .font(.system(size: width > 600 ? 26 : 20, weight: .semibold))
                    .lineLimit(1)
                    .videoLabelStyle()
                    .padding(10)
                    .padding(.bottom, labelInset)
                    .transition(.opacity)
            }
        }
        .background(.black)
        .clipped()
        .task(id: Key(active: active && online && device.webStreaming != nil, main: useMain, connection: ObjectIdentifier(device.connection))) {
            guard active, online, device.webStreaming != nil else { return }
            await stream(mainStream: useMain)
        }
        .reportsEmptyChannel(controller, device: device, channelID: channelID)
        .tracksLostSignal(CameraRef(deviceID: device.id, channelID: channelID), controller: controller,
                          watching: active && online && device.webStreaming != nil, since: $lostSince)
        .accessibilityElement()
        .accessibilityLabel(device.displayName(channelID))
    }

    private func stream(mainStream: Bool) async {
        // 從放大畫面返回：等它先放開這支攝影機的串流，才接得到
        try? await Task.sleep(for: .milliseconds(80))
        guard !Task.isCancelled else { return }
        let pool = LiveStreamPool.shared
        let (lease, new) = pool.acquire(connection: device.connection, channelID: channelID, mainStream: mainStream)
        new.onLiveLimit = onLiveLimit
        // 換畫質（或返回後畫質與放大時不同）：新串流出畫面前，先顯示剛放開的另一種串流，不會黑一下
        if new.phase != .playing,
           let (spare, old) = pool.acquireIdle(connection: device.connection, channelID: channelID, mainStream: !mainStream) {
            controller = old
            while !Task.isCancelled, new.phase != .playing, old.phase == .playing {
                try? await Task.sleep(for: .milliseconds(100))
            }
            if !Task.isCancelled { controller = new }
            pool.release(spare)
        } else {
            controller = new
        }
        while !Task.isCancelled {
            if mainStream, new.phase == .playing, !new.mainStreamLimited { probed = true }
            try? await Task.sleep(for: probed || !mainStream ? .seconds(3600) : .seconds(1))
        }
        pool.release(lease)
    }

    @ViewBuilder private var status: some View {
        if !online {
            if device.status == .online || !device.channels.isEmpty {
                message("離線", "video.slash")
            } else {
                deviceStatus
            }
        } else {
            switch controller.phase {
            case .reconnecting(let why) where why.contains("序號不符"):
                message("影像服務 Port 設定錯誤", "exclamationmark.triangle.fill", .yellow)
            case .undecodable:
                message("無法解碼", "exclamationmark.triangle.fill", .yellow)
            case .playing, .reconnecting, .connecting, .idle:
                if let t = lostSince {
                    VStack(spacing: 6) {
                        Label("訊號中斷", systemImage: "wifi.exclamationmark").foregroundStyle(.yellow)
                        Text(t, style: .timer).monospacedDigit()
                    }
                    .font(.system(size: 24, weight: .semibold)).foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(16)
                    .background(.black.opacity(0.6), in: .rect(cornerRadius: 16))
                } else if active, controller.phase != .playing {
                    ProgressView().tint(.white.opacity(0.7))
                }
            }
        }
    }

    /// 還沒連上過 DVR（自訂畫面）
    @ViewBuilder private var deviceStatus: some View {
        if case .error = device.status {
            message(device.needsPassword ? "尚未輸入密碼" : "無法連線", "exclamationmark.triangle")
        } else {
            ProgressView().tint(.white.opacity(0.7))
        }
    }

    private func message(_ text: String, _ symbol: String, _ color: Color = .white.opacity(0.7)) -> some View {
        Label(text, systemImage: symbol).font(.system(size: 24)).foregroundStyle(color)
            .multilineTextAlignment(.center).padding(8)
    }
}
