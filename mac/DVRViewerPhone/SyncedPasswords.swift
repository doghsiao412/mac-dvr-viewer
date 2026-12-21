import Foundation
import Security

/// iCloud 鑰匙圈裡的 DVR 密碼（每台設備一筆，由 Apple 端對端加密）。只在開啟「iCloud 同步」時使用。
///
/// App 平常用的仍是本機鑰匙圈（`KeychainStore`）；這裡只負責在手機之間傳遞。
/// 使用者沒有開啟 iCloud 鑰匙圈時，項目只留在這支手機，不會同步。
enum SyncedPasswords {
    private static let service = "local.dvrviewer.sync"

    private static func query(_ id: UUID) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: id.uuidString,
         kSecAttrSynchronizable: true]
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
        SecItemDelete([kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrSynchronizable: true] as CFDictionary)
    }
}
