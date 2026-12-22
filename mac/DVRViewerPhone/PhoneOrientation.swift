import UIKit

/// 手機直放時按「全畫面」：把畫面轉成橫向，影像才會真的變大；結束時轉回直向並恢復隨手機旋轉。
/// iPad 不強制轉向（四個方向都支援，視窗大小也由使用者決定）。
@MainActor
enum PhoneOrientation {
    private static let isPhone = UIDevice.current.userInterfaceIdiom == .phone
    private static var locked = false

    /// 鎖定橫向只用在手機螢幕；iPhone Duo 展開後內螢幕照常隨裝置旋轉
    fileprivate static var mask: UIInterfaceOrientationMask {
        guard isPhone else { return .all }
        return locked && !unfolded ? .landscape : .allButUpsideDown
    }

    static func lockLandscape() {
        guard isPhone, !locked else { return }
        locked = true
        refresh(request: .landscapeRight)
    }

    static func unlock() {
        guard locked else { return }
        locked = false
        refresh(request: .portrait)
    }

    /// 全畫面時摺疊／展開：展開就放開旋轉，摺回去再鎖橫向
    static func foldChanged() {
        guard locked else { return }
        refresh(request: .landscape)
    }

    private static var window: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.keyWindow
    }

    /// 寬高都充裕（iPhone Duo 展開的內螢幕）
    private static var unfolded: Bool {
        guard let t = window?.traitCollection else { return false }
        return t.horizontalSizeClass == .regular && t.verticalSizeClass == .regular
    }

    private static func refresh(request: UIInterfaceOrientationMask) {
        var vc = window?.rootViewController
        while let c = vc {   // 播放器是蓋在上面的畫面，也要更新
            c.setNeedsUpdateOfSupportedInterfaceOrientations()
            vc = c.presentedViewController
        }
        guard !unfolded else { return }   // 內螢幕不要求轉向，交給系統決定
        window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: request))
    }
}

final class PhoneAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        PhoneOrientation.mask
    }
}
