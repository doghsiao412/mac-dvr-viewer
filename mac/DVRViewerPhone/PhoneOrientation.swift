import UIKit

/// 手機直放時按「全畫面」：把畫面轉成橫向，影像才會真的變大；結束時轉回直向並恢復隨手機旋轉。
/// iPad 不強制轉向（四個方向都支援，視窗大小也由使用者決定）。
@MainActor
enum PhoneOrientation {
    private static let isPhone = UIDevice.current.userInterfaceIdiom == .phone
    private static var locked = false
    /// 在展開的內螢幕結束全畫面：外螢幕先前要求的橫向還留著，摺回去會一直停在橫向。
    /// 先只允許直向，摺回去時系統直接用直向，不會先閃一下橫向；內螢幕不受這個限制
    private static var portraitWhenFolded = false

    /// 鎖定橫向只用在手機螢幕；iPhone Duo 展開後內螢幕照常隨裝置旋轉
    fileprivate static var mask: UIInterfaceOrientationMask {
        guard isPhone else { return .all }
        if locked { return unfolded ? .allButUpsideDown : .landscape }
        return portraitWhenFolded ? .portrait : .allButUpsideDown
    }

    static func lockLandscape() {
        guard isPhone, !locked else { return }
        locked = true
        portraitWhenFolded = false
        refresh(request: .landscapeRight)
    }

    static func unlock() {
        guard locked else { return }
        locked = false
        portraitWhenFolded = unfolded
        refresh(request: .portrait)
    }

    /// 全畫面時摺疊／展開：展開就放開旋轉，摺回去再鎖橫向；展開時已結束全畫面的，摺回直向後恢復隨手機旋轉
    static func foldChanged() {
        if locked {
            refresh(request: .landscape)
        } else if portraitWhenFolded, !unfolded {
            Task {
                try? await Task.sleep(for: .seconds(1))   // 等摺疊的轉場結束
                guard portraitWhenFolded, !unfolded else { return }
                // 系統還記著進全畫面時要求的橫向，先用直向蓋掉，不然一放開限制又會轉回橫向
                refresh(request: .portrait)
                try? await Task.sleep(for: .milliseconds(300))
                guard portraitWhenFolded, !unfolded else { return }
                portraitWhenFolded = false
                updateSupported()
            }
        }
    }

    /// 有直排按鈕欄的裝置（iPhone Duo）
    static var hasVerticalBar: Bool {
        guard #available(iOS 27.1, *) else { return false }
        return window.map { $0.traitCollection.verticalBarEdge != .unspecified } ?? false
    }

    /// 正開著面板、選單或蓋在上面的畫面
    static var isPresenting: Bool { window?.rootViewController?.presentedViewController != nil }

    private static var window: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.keyWindow
    }

    /// 寬高都充裕（iPhone Duo 展開的內螢幕）
    private static var unfolded: Bool {
        guard let t = window?.traitCollection else { return false }
        return t.horizontalSizeClass == .regular && t.verticalSizeClass == .regular
    }

    private static func updateSupported() {
        var vc = window?.rootViewController
        while let c = vc {   // 播放器是蓋在上面的畫面，也要更新
            c.setNeedsUpdateOfSupportedInterfaceOrientations()
            vc = c.presentedViewController
        }
    }

    private static func refresh(request: UIInterfaceOrientationMask) {
        updateSupported()
        guard !unfolded else { return }   // 內螢幕不要求轉向，交給系統決定
        window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: request))
    }
}

final class PhoneAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        PhoneOrientation.mask
    }
}
