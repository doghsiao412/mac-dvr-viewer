import UIKit

/// 直放時按「全畫面」：把畫面轉成橫向，影像才會真的變大；結束時轉回直向並恢復隨手機旋轉。
@MainActor
enum PhoneOrientation {
    fileprivate static var mask: UIInterfaceOrientationMask = .allButUpsideDown
    private static var locked = false

    static func lockLandscape() {
        guard !locked else { return }
        locked = true
        apply(mask: .landscape, request: .landscapeRight)
    }

    static func unlock() {
        guard locked else { return }
        locked = false
        apply(mask: .allButUpsideDown, request: .portrait)
    }

    private static func apply(mask m: UIInterfaceOrientationMask, request: UIInterfaceOrientationMask) {
        mask = m
        guard let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first else { return }
        scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        // iPhone Duo 在全畫面時展開：內螢幕不要求轉向，交給系統決定
        if let t = scene.keyWindow?.traitCollection, t.horizontalSizeClass == .regular, t.verticalSizeClass == .regular { return }
        scene.requestGeometryUpdate(.iOS(interfaceOrientations: request))
    }
}

final class PhoneAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        PhoneOrientation.mask
    }
}
