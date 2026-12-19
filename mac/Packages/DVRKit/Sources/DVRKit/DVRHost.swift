import Foundation

/// DVR 主機名稱的整理與網址組裝。
///
/// 使用者可能輸入 `http://1.2.3.4/`、`1.2.3.4:8080`、`[fe80::1]` 或不加中括號的 IPv6；
/// 直接塞進 `"http://\(host):\(port)/"` 會組出錯誤網址或 `nil`。這裡統一整理成不含 scheme、路徑、
/// 中括號的主機名稱來儲存，組網址時再依需要加上中括號。
public enum DVRHost {
    /// 整理使用者輸入：去掉前後空白、`http://` 等 scheme、路徑、IPv6 中括號；
    /// 若帶有 Port（`host:8080`、`[::1]:8080`）則一併取出。
    public static func normalize(_ raw: String) -> (host: String, port: Int?) {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let r = s.range(of: "://") { s = String(s[r.upperBound...]) }
        if let slash = s.firstIndex(of: "/") { s = String(s[..<slash]) }
        if let at = s.lastIndex(of: "@") { s = String(s[s.index(after: at)...]) }   // user@host
        // [IPv6] 或 [IPv6]:port
        if s.hasPrefix("["), let close = s.firstIndex(of: "]") {
            let inner = String(s[s.index(after: s.startIndex)..<close])
            let rest = s[s.index(after: close)...]
            let port = rest.hasPrefix(":") ? validPort(String(rest.dropFirst())) : nil
            return (inner, port)
        }
        // 只有一個冒號：host:port（兩個以上是 IPv6，不拆）
        if s.filter({ $0 == ":" }).count == 1, let colon = s.firstIndex(of: ":") {
            let port = validPort(String(s[s.index(after: colon)...]))
            return (String(s[..<colon]), port)
        }
        return (s, nil)
    }

    /// 網址中的主機部分：IPv6 加中括號（zone 的 `%` 編碼成 `%25`）
    public static func urlHost(_ host: String) -> String {
        guard host.contains(":"), !host.hasPrefix("[") else { return host }
        return "[" + host.replacingOccurrences(of: "%", with: "%25") + "]"
    }

    /// 組出 `scheme://host:port/path`；主機名稱不合法時回傳 nil（不會當掉）
    public static func url(scheme: String, host: String, port: Int, path: String = "/") -> URL? {
        guard !host.isEmpty, (1...65535).contains(port) else { return nil }
        let p = path.hasPrefix("/") ? path : "/" + path
        guard let url = URL(string: "\(scheme)://\(urlHost(host)):\(port)\(p)"), url.host() != nil else { return nil }
        return url
    }

    /// 主機名稱能否組成合法網址
    public static func isValid(_ host: String) -> Bool {
        url(scheme: "http", host: host, port: 80) != nil
    }

    private static func validPort(_ s: String) -> Int? {
        Int(s).flatMap { (1...65535).contains($0) ? $0 : nil }
    }
}
