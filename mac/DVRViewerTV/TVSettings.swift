import SwiftUI

/// 設定的儲存鍵與選項。只存在這台 Apple TV，不同步
enum TVSettings {
    /// 每頁分割數；0＝自動
    static let capacity = "tv.capacity"
    static let quality = "tv.quality"
    static let aspect = "tv.aspect"
    static let labels = "tv.alwaysShowLabels"
    /// 自動輪播的秒數；0＝關閉
    static let patrol = "tv.patrolSeconds"
    /// 沒有操作多久後回到監控牆（分）；0＝不要
    static let autoReturn = "tv.autoReturnMinutes"
    static let pixelShift = "tv.pixelShift"
    static let night = "tv.night"
    static let nightFrom = "tv.nightFrom"
    static let nightTo = "tv.nightTo"
    static let openWall = "tv.openWallAtLaunch"
    static let sound = "tv.sound"

    static let defaultPatrol = 20, defaultAutoReturn = 5, defaultNightFrom = 22, defaultNightTo = 6
}

/// 監控牆的畫質
enum WallQuality: String, CaseIterable {
    /// high（預設）：全部用主串流。auto：大格子用主串流、小格子用子串流，解碼量少很多。過熱時兩者都暫時改用子串流
    case high, auto, smooth

    static let standard = high

    var title: String {
        switch self {
        case .auto: "自動"
        case .high: "高畫質"
        case .smooth: "流暢"
        }
    }

    /// 格子多寬以上用主串流（畫面寬度為 1920）：4 分割以下、以及一大多小的大格
    static let mainStreamWidth: CGFloat = 800
}

/// 夜間調暗
enum NightDimming: String, CaseIterable {
    case off, dim, dark

    var title: String {
        switch self {
        case .off: "關閉"
        case .dim: "調暗"
        case .dark: "很暗"
        }
    }

    /// 蓋在畫面上的黑色濃度
    var opacity: Double {
        switch self {
        case .off: 0
        case .dim: 0.45
        case .dark: 0.75
        }
    }
}
