import Foundation
import Security

/// iCloud 鑰匙圈裡的 DVR 密碼（每台設備一筆，由 Apple 端對端加密）。只在開啟「iCloud 同步」時使用。
///
/// App 平常用的仍是本機鑰匙圈（`KeychainStore`）；這裡只負責在裝置之間傳遞。
/// 使用者沒有開啟 iCloud 鑰匙圈時，項目只留在這台裝置，不會同步。
///
/// Apple TV 不參與 iCloud 鑰匙圈（Apple 文件 `kSecAttrSynchronizable`）：其他裝置的密碼到不了，要在電視上輸入一次。
/// 所以這裡在 tvOS 什麼都不做，密碼只放本機鑰匙圈。
#if os(tvOS)
enum SyncedPasswords {
    static func password(for id: UUID) -> String? { nil }
    @discardableResult static func set(_ password: String, for id: UUID) -> Bool { true }
    static func delete(_ id: UUID) {}
    static func deleteAll() {}
}
#else
enum SyncedPasswords {
    private static let service = "local.dvrviewer.sync"

    private static var base: [CFString: Any] {
        var q: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrSynchronizable: true]
        #if os(macOS)
        // Mac 版的 Bundle ID 不同：用 iPhone 版的鑰匙圈群組才看得到同一批密碼（權限在 Config/Mac.entitlements）
        q[kSecAttrAccessGroup] = "P97GT4S4XG.io.github.doghsiao412.dvrviewer"
        q[kSecUseDataProtectionKeychain] = true
        #endif
        return q
    }

    private static func query(_ id: UUID) -> [CFString: Any] {
        base.merging([kSecAttrAccount: id.uuidString]) { $1 }
    }

    static func password(for id: UUID) -> String? {
        var q = query(id)
        q[kSecReturnData] = true
        q[kSecMatchLimit] = kSecMatchLimitOne
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }

    @discardableResult
    static func set(_ password: String, for id: UUID) -> Bool {
        let data = Data(password.utf8)
        let st = SecItemUpdate(query(id) as CFDictionary, [kSecValueData: data] as CFDictionary)
        if st == errSecSuccess { return true }
        guard st == errSecItemNotFound else { return false }
        var add = query(id)
        add[kSecValueData] = data
        add[kSecAttrLabel] = "DVR Viewer 設備密碼（iCloud 同步）"
        add[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
    }

    static func delete(_ id: UUID) { SecItemDelete(query(id) as CFDictionary) }

    static func deleteAll() {
        var q = base
        #if os(macOS)
        q[kSecMatchLimit] = kSecMatchLimitAll   // macOS 預設只刪一筆
        #endif
        SecItemDelete(q as CFDictionary)
    }
}
#endif
