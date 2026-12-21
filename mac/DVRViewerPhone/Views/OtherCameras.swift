import DVRKit
import SwiftUI

/// iPad 單一攝影機畫面下方：同一台 DVR 其他攝影機的即時小畫面，點一下換到主畫面。
/// 依剩餘空間決定排幾欄幾列，格子盡量大；放不下全部時只顯示前面幾支（左側清單仍可選其他的）。
struct OtherCameras: View {
    let device: DeviceModel
    let current: String
    let active: Bool
    let onSelect: (String) -> Void

    private static let spacing: CGFloat = 8
    static let minTile: CGFloat = 160

    var body: some View {
        let list = device.videoChannels.filter { $0.id != current && device.isOnline($0.id) }
        GeometryReader { geo in
            if let p = Self.plan(for: geo.size, total: list.count) {
                VStack(spacing: Self.spacing) {
                    ForEach(0..<((p.count + p.cols - 1) / p.cols), id: \.self) { row in
                        HStack(spacing: Self.spacing) {
                            ForEach(list[(row * p.cols)..<min((row + 1) * p.cols, p.count)], id: \.id) { ch in
                                GridTile(device: device, channel: ch, active: active, preferSubStream: true) { onSelect(ch.id) }
                                    .frame(width: p.width, height: p.width * 9 / 16)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .center)
            }
        }
    }

    /// 顯示支數盡量多（格寬至少 minTile），同樣支數時選格子最大的排法；空間不夠放一格時為 nil
    static func plan(for size: CGSize, total: Int) -> (cols: Int, count: Int, width: CGFloat)? {
        for n in stride(from: min(total, 24), through: 1, by: -1) {
            var best: (cols: Int, count: Int, width: CGFloat)?
            for rows in 1...min(n, 6) {
                let cols = (n + rows - 1) / rows
                let w = min((size.width - spacing * CGFloat(cols - 1)) / CGFloat(cols),
                            (size.height - spacing * CGFloat(rows - 1)) / CGFloat(rows) * 16 / 9)
                if w > best?.width ?? 0 { best = (cols, n, w) }
            }
            if let best, best.width >= minTile { return best }
        }
        return nil
    }
}
