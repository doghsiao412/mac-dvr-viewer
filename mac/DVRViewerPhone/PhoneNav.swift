import Foundation
import Observation
import SwiftUI

/// 左側（DVR 清單／分欄時的所有攝影機）選取的項目
enum WideItem: Hashable {
    /// 一台 DVR 的分割畫面
    case grid(UUID)
    /// 單一攝影機
    case camera(CameraRef)
}

/// 導覽狀態：只有一份，由 NavigationSplitView 依可用寬度自動呈現成單欄（外螢幕）或左右分欄（展開內螢幕）。
/// 摺疊／展開時系統沿用同一個選取與路徑，使用者停在原本的畫面（Apple 對 iPhone Duo 建議的做法）。
@Observable
@MainActor
final class PhoneNav {
    /// 左側選取
    var selection: WideItem?
    /// 右側從選取項目再推入的畫面（分割畫面 → 單頻道 → 回放）
    var path: [PhoneRoute] = [] { didSet { if path != oldValue { fullScreen = false } } }
    /// 全畫面：隱藏導覽列、狀態列與左側清單，只留影像（換到別的畫面時自動結束；
    /// 分欄時左右滑換攝影機不算換畫面，維持全畫面）
    var fullScreen = false

    // 畫面回報的目前狀態（左右滑換了攝影機、回放播到哪裡）；只在版面改變後重建畫面時讀取，不觸發畫面更新
    @ObservationIgnored var liveChannel: CameraRef?
    @ObservationIgnored var playbackChannel: CameraRef?
    @ObservationIgnored var playbackTime: Date?
    @ObservationIgnored private var layoutChangedAt: Date?
    @ObservationIgnored private var lastSizeClass: UserInterfaceSizeClass?

    /// 由最外層畫面在每次計算版面時呼叫（早於子畫面出現），記下寬度類別何時改變（摺疊／展開）
    func note(sizeClass: UserInterfaceSizeClass?) {
        if let last = lastSizeClass, last != sizeClass { layoutChangedAt = Date() }
        lastSizeClass = sizeClass
    }

    /// 剛換過版面（畫面若因此被重建，沿用原本的攝影機與回放時間）
    var justChangedLayout: Bool {
        guard let t = layoutChangedAt else { return false }
        return Date().timeIntervalSince(t) < 2
    }
}

extension EnvironmentValues {
    /// 讓單頻道、回放畫面回報目前狀態、切換全畫面
    @Entry var phoneNav: PhoneNav?
    /// 目前是左右分欄（左側已列出所有攝影機，單頻道畫面不必再列頻道清單）
    @Entry var phoneSplitLayout = false
}
