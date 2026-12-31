import Foundation
import Observation
import SwiftUI

/// 左側（DVR 清單／分欄時的所有攝影機）選取的項目
enum WideItem: Hashable {
    /// 一台 DVR 的分割畫面
    case grid(UUID)
    /// 單一攝影機
    case camera(CameraRef)
    /// 自訂畫面（可跨 DVR）
    case custom(UUID)
}

/// 導覽狀態：只有一份，由 NavigationSplitView 依可用寬度自動呈現成單欄（外螢幕）或左右分欄（展開內螢幕）。
/// 摺疊／展開時系統沿用同一個選取與路徑，使用者停在原本的畫面（Apple 對 iPhone Duo 建議的做法）。
@Observable
@MainActor
final class PhoneNav {
    /// 左側選取
    var selection: WideItem? { didSet { if selection != oldValue { gridPage = 0 } } }
    /// 右側從選取項目再推入的畫面（分割畫面 → 單頻道 → 回放）
    var path: [PhoneRoute] = [] { didSet { if path != oldValue, !keepFullScreen { fullScreen = false } } }
    /// 全畫面：隱藏導覽列、狀態列與左側清單，只留影像（換到別的畫面時自動結束；
    /// 分欄時左右滑換攝影機不算換畫面，維持全畫面）
    var fullScreen = false

    /// 分欄時使用者自己收起／打開左側清單
    var columns: NavigationSplitViewVisibility = .all
    /// 「初始畫面」只在開啟 App 時套用一次
    @ObservationIgnored var appliedStart = false

    /// 摺疊時重排路徑（同一個畫面），不算換畫面
    @ObservationIgnored var keepFullScreen = false

    /// 推入下一個畫面並維持全畫面（例如橫向滿版看即時影像時進入回放）
    func pushKeepingFullScreen(_ route: PhoneRoute) {
        let f = fullScreen
        path.append(route)
        fullScreen = f
    }

    /// 滿版影像沒有導覽列，由畫面上的按鈕返回
    func goBack() {
        if !path.isEmpty { path.removeLast() }
        else if case .camera(let r) = selection { selection = .grid(r.deviceID) }
    }

    /// 正在看的自訂畫面：放大、回放時左右滑在這些攝影機之間切換
    var customID: UUID? { if case .custom(let id) = selection { id } else { nil } }

    /// 左右滑換過之後的攝影機，是不是仍屬於這個畫面（自訂畫面可以換到別台 DVR）
    func follows(_ c: CameraRef, from r: CameraRef) -> Bool { customID != nil || c.deviceID == r.deviceID }

    /// 回放還可以從書籤跳到別台 DVR
    func followsPlayback(_ c: CameraRef, from r: CameraRef) -> Bool { follows(c, from: r) || playbackJumpOrigin == r }

    // 單頻道、回放畫面回報目前的攝影機（左右滑換過也會更新）：左側清單據此標出正在看哪一支
    var liveChannel: CameraRef?
    var playbackChannel: CameraRef?
    /// 同時回放的攝影機、是不是放大其中一支
    @ObservationIgnored var playbackTiles: (cameras: [CameraRef], enlarged: Bool) = ([], false)
    /// 從書籤跳到別台 DVR，或一起回放別台的攝影機：開啟回放時的攝影機（路徑上仍是這一支）
    @ObservationIgnored var playbackJumpOrigin: CameraRef?
    // 回放播到的時間：只在版面改變後重建畫面時讀取，不觸發畫面更新
    @ObservationIgnored var playbackTime: Date?
    @ObservationIgnored var playbackMarks: (start: Date?, end: Date?) = (nil, nil)
    /// 回放的倍速、暫停、聲音與時間軸縮放：同樣只在重建畫面時讀取
    struct PlaybackControls { var speed = 1.0, paused = false, audio = false, zoom = 6.0 }
    @ObservationIgnored var playbackControls = PlaybackControls()
    /// 分割畫面看到第幾頁
    @ObservationIgnored var gridPage = 0
    @ObservationIgnored private var layoutChangedAt: Date?
    @ObservationIgnored private var lastSizeClass: UserInterfaceSizeClass?

    /// 由最外層畫面在每次計算版面時呼叫（早於子畫面出現），記下寬度類別何時改變（摺疊／展開）
    func note(sizeClass: UserInterfaceSizeClass?) {
        if let last = lastSizeClass, last != sizeClass { layoutChangedAt = Date() }
        lastSizeClass = sizeClass
    }

    /// 版面沒變但畫面即將重建：和摺疊／展開一樣，從原本的攝影機與回放時間接續
    func willRebuild() { layoutChangedAt = Date() }

    /// 右側目前正在看的攝影機（分割畫面點進去的單頻道、回放）
    var watching: CameraRef? {
        switch path.last {
        case .live(let r):
            if let c = liveChannel, follows(c, from: r) { return c }
            return r
        case .playback(let r):
            if let c = playbackChannel, followsPlayback(c, from: r) { return c }
            return r
        case .bookmark(let b): return playbackChannel ?? b.camera
        default:
            if case .camera(let r) = selection { return liveChannel?.deviceID == r.deviceID ? liveChannel : r }
            return nil
        }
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
}
