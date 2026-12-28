import DVRKit
import SwiftUI

/// 新增／編輯 DVR。儲存前會實際登入測試；密碼只存在這台 Apple TV 的鑰匙圈。
struct DeviceEditorView: View {
    /// nil＝新增
    let id: UUID?

    @Environment(TVStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var host = ""
    /// Port 留白＝用預設值
    @State private var port = ""
    @State private var username = ""
    @State private var password = ""
    @State private var servicePort = ""
    @State private var testing = false
    @State private var result: (text: String, ok: Bool)?
    @State private var confirmDelete = false
    @State private var loaded = false
    @FocusState private var passwordFocused: Bool

    private static let defaultPort = 80, defaultServicePort = 6036

    private var device: DeviceModel? { id.flatMap { store.device($0) } }

    private static func number(_ text: String, default d: Int) -> Int? {
        let t = text.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? d : Int(t).flatMap { (1...65535).contains($0) ? $0 : nil }
    }

    private var canSave: Bool {
        !testing && !host.trimmingCharacters(in: .whitespaces).isEmpty && !username.isEmpty
            && Self.number(port, default: Self.defaultPort) != nil && Self.number(servicePort, default: Self.defaultServicePort) != nil
            && (id != nil && device?.needsPassword != true || !password.isEmpty)
    }

    var body: some View {
        Form {
            if let r = result {
                Label(r.text, systemImage: r.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(r.ok ? .green : .yellow)
            } else if case .error(let e)? = device?.status {
                Label(e, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
            }
            Section {
                TextField("IP 或主機名稱", text: $host)
                    .keyboardType(.asciiCapable)   // 不用 .URL：中文使用者會跳出注音鍵盤
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("網頁 Port（預設 80）", text: $port).keyboardType(.numberPad)
                TextField("影像服務 Port（留白會自動帶入）", text: $servicePort).keyboardType(.numberPad)
                TextField("名稱（例如：公司 DVR）", text: $name)
            } header: {
                Text("DVR 位址")
            } footer: {
                Text("影像服務 Port 在同時看超過 6 路時使用，只有路由器把它轉發成不同號碼時才需要填。")
            }
            // 密碼一定要是最後一個輸入欄：後面還有輸入欄時，tvOS 鍵盤固定顯示「下一個」，submitLabel 沒有作用
            Section("登入") {
                TextField("帳號", text: $username).textContentType(.username)
                    .keyboardType(.asciiCapable).textInputAutocapitalization(.never).autocorrectionDisabled()
                SecureField(id == nil || device?.needsPassword == true ? "密碼" : "密碼（留空表示不變更）", text: $password)
                    .textContentType(.password)
                    .focused($passwordFocused)
                    .onSubmit { if canSave { Task { await save() } } }
            }
            Section {
                Button {
                    Task { await save() }
                } label: {
                    HStack { Text(id == nil ? "測試並加入" : "測試並儲存"); if testing { ProgressView() } }
                }
                .disabled(!canSave)
                if let device {
                    Button("重新連線") { device.reconnect(retryLogin: true); dismiss() }.disabled(testing)
                    Button("移除這台 DVR…", role: .destructive) { confirmDelete = true }.disabled(testing)
                }
            } footer: {
                Text("密碼存在這台 Apple TV 的鑰匙圈，不會同步。這類 DVR 以未加密的 HTTP 傳送登入資訊，從外面連線時可能被他人攔截。")
            }
        }
        .navigationTitle(id == nil ? "加入 DVR" : "編輯 DVR")
        .onAppear(perform: load)
        .confirmationDialog("移除「\(device?.config.name ?? "")」？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("移除", role: .destructive) {
                if let device { store.delete(device) }
                dismiss()
            }
        } message: {
            Text((id.map(store.bookmarks.contains(device:)) == true ? "這台 DVR 的錄影書籤也會一起刪除。" : "") + (store.sync.enabled ? "已開啟 iCloud 同步：其他裝置上的這台 DVR 也會一起移除。DVR 本身與錄影不受影響。" : "只會從這個 App 移除，DVR 本身與錄影不受影響。"))
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let c = device?.config else { return }
        name = c.name; host = c.host; username = c.username
        port = c.port == Self.defaultPort ? "" : String(c.port)
        servicePort = c.servicePort.map { $0 == Self.defaultServicePort ? "" : String($0) } ?? ""
        // 從 iCloud 帶入的 DVR 只缺密碼：直接停在密碼欄
        if device?.needsPassword == true { Task { passwordFocused = true } }
    }

    private func save() async {
        let n = DVRHost.normalize(host)   // 去掉 http://、路徑；位址帶 Port 時一併帶入
        guard DVRHost.isValid(n.host) else {
            result = ("主機名稱格式不正確：請輸入 IP（例如 192.168.1.100）或主機名稱（例如 mydvr.ddns.net）", false)
            return
        }
        host = n.host
        if let p = n.port { port = String(p) }
        guard let p = Self.number(port, default: Self.defaultPort), let sp = Self.number(servicePort, default: Self.defaultServicePort) else { return }
        testing = true
        result = nil
        defer { testing = false }

        var c = device?.config ?? DeviceConfig(name: "", host: n.host, port: p, username: username)
        c.host = n.host
        c.port = p
        c.username = username
        c.servicePort = sp == Self.defaultServicePort ? nil : sp
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        c.name = trimmed.isEmpty ? c.host : trimmed

        let pw = password, key = c.id
        let test = DVRConnection(host: c.host, port: p, username: c.username, servicePort: sp) {
            pw.isEmpty ? try KeychainStore.password(for: key) : pw
        }
        do {
            let channels = try await test.connect()
            // 影像服務 Port 保持預設時，自動帶入 DVR 自己設定的 Port
            if c.servicePort == nil, let d = await test.detectedServicePort, d != Self.defaultServicePort { c.servicePort = d }
            await test.disconnect()
            try store.save(c, password: pw.isEmpty ? nil : pw)
            result = ("連線成功，\(channels.count) 個頻道", true)
            try? await Task.sleep(for: .seconds(1))
            dismiss()
        } catch {
            await test.disconnect()
            result = ("連線失敗：\(DeviceModel.describe(error))", false)
        }
    }
}
