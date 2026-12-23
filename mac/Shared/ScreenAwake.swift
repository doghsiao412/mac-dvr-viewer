#if !os(macOS)
import UIKit

/// 看影像或下載時不自動鎖定螢幕（Apple TV：不進入螢幕保護程式）。每個畫面用自己的 ID 登記：
/// 換畫面或分頁時，新畫面出現可能早於舊畫面消失，直接開關系統設定會互相蓋掉。
@MainActor
enum ScreenAwake {
    private static var owners: Set<UUID> = []

    static func set(_ owner: UUID, _ on: Bool) {
        if on { owners.insert(owner) } else { owners.remove(owner) }
        UIApplication.shared.isIdleTimerDisabled = !owners.isEmpty
    }
}
#endif
