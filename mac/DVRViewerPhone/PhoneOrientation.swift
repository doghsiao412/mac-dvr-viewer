import UIKit

/// 手機直放時按「全畫面」：把畫面轉成橫向，影像才會真的變大；結束時轉回直向並恢復隨手機旋轉。
/// iPad 不強制轉向（四個方向都支援，視窗大小也由使用者決定）。
///
/// iPhone Duo 只改「允許的方向」，不向系統要求轉向：系統會一直記著外螢幕要求過的方向，
/// 展開後內螢幕也照用、不再跟著手機轉，而內螢幕不接受轉向要求（UISceneError 101），留下的要求蓋不掉。
@MainActor
enum PhoneOrientation {
    private static let isPhone = UIDevice.current.userInterfaceIdiom == .phone
    private static var locked = false
    /// iPhone Duo 結束全畫面後先只允許直向，外螢幕才會轉回直的；在內螢幕結束的，摺回去時也直接是直向。
    /// 內螢幕不受這個限制
    private static var portraitOnly = false
    /// 結束全畫面時手機是橫拿的：等手機轉到別的方向才放開，不然會馬上又轉回橫向
    private static var heldOrientation: UIDeviceOrientation?
    private static var rotationObserver: NSObjectProtocol?

    /// 鎖定橫向只用在手機螢幕；iPhone Duo 展開後內螢幕照常隨裝置旋轉
    fileprivate static var mask: UIInterfaceOrientationMask {
        guard isPhone else { return .all }
        if locked { return unfolded ? .allButUpsideDown : .landscape }
        return portraitOnly ? .portrait : .allButUpsideDown
    }

    static func lockLandscape() {
        guard isPhone, !locked else { return }
        locked = true
        portraitOnly = false
        refresh(request: .landscapeRight)
    }

    static func unlock() {
        guard locked else { return }
        locked = false
        if isFoldable {
            portraitOnly = true
            let held = UIDevice.current.orientation
            heldOrientation = held.isLandscape ? held : nil
            releaseWhenPortrait()
        }
        refresh(request: .portrait)
    }

    /// 全畫面時摺疊／展開：展開就放開旋轉，摺回去再鎖橫向；展開時已結束全畫面的，摺回直向後恢復隨手機旋轉
    static func foldChanged() {
        if locked { refresh(request: .landscape) } else { releaseWhenPortrait() }
    }

    /// 外螢幕已經轉回直向：恢復隨手機旋轉
    private static func releaseWhenPortrait() {
        guard portraitOnly else { return }
        if rotationObserver == nil {
            rotationObserver = NotificationCenter.default.addObserver(
                forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main
            ) { _ in MainActor.assumeIsolated { releaseWhenPortrait() } }
        }
        Task {
            try? await Task.sleep(for: .seconds(1))   // 等摺疊或轉向的轉場結束
            guard portraitOnly, !unfolded else { return }
            if let held = heldOrientation {
                let now = UIDevice.current.orientation
                guard now.isValidInterfaceOrientation, now != held else { return }
            }
            portraitOnly = false
            updateSupported()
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

    /// iPhone Duo。展開後直放時沒有直排按鈕欄，所以也看是不是展開的
    private static var isFoldable: Bool { isPhone && (hasVerticalBar || unfolded) }

    private static func updateSupported() {
        var vc = window?.rootViewController
        while let c = vc {   // 播放器是蓋在上面的畫面，也要更新
            c.setNeedsUpdateOfSupportedInterfaceOrientations()
            vc = c.presentedViewController
        }
    }

    private static func refresh(request: UIInterfaceOrientationMask) {
        updateSupported()
        guard !isFoldable else { return }
        window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: request))
    }
}

final class PhoneAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        PhoneOrientation.mask
    }
}
