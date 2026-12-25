import SwiftUI

/// 把格子的主串流結果回報給設備：主串流沒有資料（自動改子串流）→ 可能是空頻道；主串流有畫面 → 不是空頻道
private struct EmptyChannelReport: ViewModifier {
    let controller: LiveTileController
    let device: DeviceModel
    let channelID: String

    private enum Result: Equatable { case noData, ok }

    private var result: Result? {
        guard controller.requestedMainStream else { return nil }
        // 主串流曾經有畫面就不是空頻道，只是暫時中斷
        if controller.mainStreamLimited { return controller.mainStreamWorked ? nil : .noData }
        return controller.phase == .playing ? .ok : nil
    }

    func body(content: Content) -> some View {
        content.onChange(of: result, initial: true) { _, r in
            switch r {
            case .noData: device.noteMainStreamNoData(channelID)
            case .ok: device.noteMainStreamOK(channelID)
            case nil: break
            }
        }
    }
}

extension View {
    func reportsEmptyChannel(_ controller: LiveTileController, device: DeviceModel, channelID: String) -> some View {
        modifier(EmptyChannelReport(controller: controller, device: device, channelID: channelID))
    }
}
