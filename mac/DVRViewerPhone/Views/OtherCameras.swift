import DVRKit
import SwiftUI

/// iPad 單一攝影機畫面下方：同一台 DVR（或同一個自訂畫面）其他攝影機的即時小畫面，點一下換到主畫面。
/// 依剩餘空間決定排幾欄幾列，格子盡量大；放不下全部時改成左右滑動（滑到才開始播放）。
struct OtherCameras: View {
    @Environment(PhoneStore.self) private var store
    let cameras: [CameraRef]
    let current: CameraRef
    let active: Bool
    let onSelect: (CameraRef) -> Void

    private static let spacing: CGFloat = 8
    static let minTile: CGFloat = 140

    var body: some View {
        let list = cameras.filter { $0 != current }
        let mixed = Set(cameras.map(\.deviceID)).count > 1
        GeometryReader { geo in
            if let p = Self.plan(for: geo.size, total: list.count) {
                VStack(spacing: Self.spacing) {
                    ForEach(0..<((list.count + p.cols - 1) / p.cols), id: \.self) { row in
                        HStack(spacing: Self.spacing) {
                            ForEach(list[(row * p.cols)..<min((row + 1) * p.cols, list.count)], id: \.self) { tile($0, width: p.width, showsDevice: mixed) }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .center)
            } else if let p = Self.scrollPlan(for: geo.size), !list.isEmpty {
                ScrollView(.horizontal) {
                    LazyHGrid(rows: Array(repeating: GridItem(.fixed(p.width * 9 / 16), spacing: Self.spacing), count: p.rows),
                              spacing: Self.spacing) {
                        ForEach(list, id: \.self) { tile($0, width: p.width, showsDevice: mixed) }
                    }
                }
            }
        }
    }

    @ViewBuilder private func tile(_ ref: CameraRef, width: CGFloat, showsDevice: Bool) -> some View {
        if let device = store.device(ref.deviceID) {
            GridTile(device: device, channelID: ref.channelID, active: active, showsDevice: showsDevice, preferSubStream: true) { onSelect(ref) }
                .frame(width: width, height: width * 9 / 16)
        }
    }

    /// 全部排得下時格子最大的排法；格寬會小於 minTile（或超過 24 支）時為 nil
    static func plan(for size: CGSize, total: Int) -> (cols: Int, width: CGFloat)? {
        guard (1...24).contains(total) else { return nil }
        var best: (cols: Int, width: CGFloat) = (1, 0)
        for rows in 1...min(total, 6) {
            let cols = (total + rows - 1) / rows
            let w = min((size.width - spacing * CGFloat(cols - 1)) / CGFloat(cols),
                        (size.height - spacing * CGFloat(rows - 1)) / CGFloat(rows) * 16 / 9)
            if w > best.width { best = (cols, w) }
        }
        return best.width >= minTile ? best : nil
    }

    /// 左右滑動時的列數與格寬；高度連一列都放不下時為 nil
    static func scrollPlan(for size: CGSize) -> (rows: Int, width: CGFloat)? {
        let rows = Int((size.height + spacing) / (minTile * 9 / 16 + spacing))
        guard rows >= 1, size.width >= minTile else { return nil }
        return (rows, min((size.height - spacing * CGFloat(rows - 1)) / CGFloat(rows) * 16 / 9, size.width))
    }
}
