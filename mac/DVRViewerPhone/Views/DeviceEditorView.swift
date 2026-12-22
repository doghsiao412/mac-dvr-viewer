import DVRKit
import SwiftUI

/// 新增／編輯 DVR。儲存前會實際登入測試；密碼只存在 iPhone 鑰匙圈。
struct DeviceEditorView: View {
    @Environment(PhoneStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let target: EditorTarget

    @State private var name = ""
    @State private var host = ""
    /// Port 欄留白＝用預設值（欄位以灰色提示字顯示 80、6036）
    @State private var port = ""
    @State private var username = ""
    @State private var password = ""
    @State private var servicePort = ""
    @State private var testing = false
    @State private var result: String?
    @State private var resultOK = false

    /// 欄位順序；鍵盤的「下一個」依此跳
    private enum Field: Int { case name, host, port, username, password, servicePort, shownPassword }
    @FocusState private var focus: Field?
    @State private var showPassword = false

    private var isNew: Bool { if case .new = target { return true } else { return false } }

    static let defaultPort = 80
    static let defaultServicePort = 6036

    /// 留白用預設值；有輸入就用輸入的，不是 1–65535 的數字時為 nil
    private static func portNumber(_ text: String, default d: Int) -> Int? {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return d }
        return Int(t).flatMap { (1...65535).contains($0) ? $0 : nil }
    }

    private var canSave: Bool {
        !testing && !host.trimmingCharacters(in: .whitespaces).isEmpty && !username.isEmpty
            && Self.portNumber(port, default: Self.defaultPort) != nil
            && Self.portNumber(servicePort, default: Self.defaultServicePort) != nil && (!isNew || !password.isEmpty)
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in
                Form {
                    Section("DVR 位址") {
                        TextField("名稱（例如：公司 DVR）", text: $name)
                            .focused($focus, equals: .name)
                            .submitLabel(.next)
                        TextField("IP 或主機名稱", text: $host)
                            .keyboardType(.asciiCapable)   // 不用 .URL：中文使用者會跳出注音鍵盤
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .focused($focus, equals: .host)
                            .submitLabel(.next)
                        portField("網頁 Port", text: $port, default: Self.defaultPort, field: .port)
                    }
                    Section {
                        TextField("帳號", text: $username)
                            .keyboardType(.asciiCapable)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .textContentType(.username)
                            .focused($focus, equals: .username)
                            .submitLabel(.next)
                        passwordField
                    } header: {
                        Text("登入")
                    } footer: {
                        Text("密碼儲存在這台裝置的鑰匙圈。注意：此類 DVR 以未加密的 HTTP 傳送登入資訊，經網際網路連線時建議使用 VPN。")
                    }
                    if let result {
                        Section {
                            Label(result, systemImage: resultOK ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(resultOK ? .green : .red)
                        }
                        .id("result")
                    }
                    // 多數人不用改，說明又長：放最後，不要隔在位址與帳號密碼中間
                    Section {
                        portField("影像服務 Port", text: $servicePort, default: Self.defaultServicePort, field: .servicePort)
                    } header: {
                        Text("進階")
                    } footer: {
                        Text("兩個 Port 留白就用灰色的預設值。網頁 Port 是 DVR 網頁的連接埠；「影像服務 Port」用於同時看超過 6 路即時影像，留白時連線成功後會自動帶入 DVR 自己設定的 Port（DVR「網路 → 連接埠」中的伺服器 Port）。只有路由器把它轉發成不同號碼時，才需要手動填外部 Port；填錯時畫面會顯示「影像服務 Port 設定錯誤」。")
                    }
                }
                .scrollDismissesKeyboard(.interactively)
                .onChange(of: result) { _, new in
                    if new != nil { withAnimation { scroll.scrollTo("result", anchor: .center) } }
                }
            }
            .onSubmit { next() }
            .navigationTitle(isNew ? "加入 DVR" : "編輯 DVR")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if testing {
                        ProgressView()
                    } else {
                        Button(isNew ? "測試並加入" : "測試並儲存") { submit() }
                            .disabled(!canSave)
                    }
                }
                // 數字鍵盤沒有換行鍵
                ToolbarItemGroup(placement: .keyboard) {
                    if focus == .port || focus == .servicePort {
                        Spacer()
                        Button(focus == .port ? "下一個" : "完成") { next() }
                    }
                }
            }
            .interactiveDismissDisabled(testing)
            .onAppear(perform: load)
        }
    }

    private func portField(_ title: String, text: Binding<String>, default d: Int, field: Field) -> some View {
        LabeledContent(title) {
            TextField(String(d), text: text)
                .keyboardType(.numberPad)
                .multilineTextAlignment(.trailing)
                .focused($focus, equals: field)
        }
        .contentShape(.rect)
        .onTapGesture { focus = field }   // 點整列都能輸入
    }

    private var passwordField: some View {
        HStack {
            // 兩個欄位都留在畫面上，只切換顯示哪一個：把 SecureField 拿掉的話，系統會以為登入完成，跳出「要儲存密碼嗎？」
            ZStack {
                let prompt = isNew ? "密碼" : "密碼（留空表示不變更）"
                SecureField(prompt, text: $password)
                    .textContentType(.password)
                    .focused($focus, equals: .password)
                    .opacity(showPassword ? 0 : 1)
                    .allowsHitTesting(!showPassword)
                    .accessibilityHidden(showPassword)
                TextField(prompt, text: $password)
                    .keyboardType(.asciiCapable)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focus, equals: .shownPassword)
                    .opacity(showPassword ? 1 : 0)
                    .allowsHitTesting(showPassword)
                    .accessibilityHidden(!showPassword)
            }
            .submitLabel(isNew ? .join : .done)
            if !password.isEmpty {
                Button {
                    let editing = focus == .password || focus == .shownPassword
                    showPassword.toggle()
                    if editing { focus = passwordFocus }   // 換成另一個欄位後接著輸入
                } label: {
                    Image(systemName: showPassword ? "eye.slash" : "eye").foregroundStyle(Color.secondary)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(showPassword ? "隱藏密碼" : "顯示密碼")
            }
        }
    }

    private var passwordFocus: Field { showPassword ? .shownPassword : .password }

    /// 鍵盤的「下一個」：跳到下一欄；密碼之後直接測試並加入
    private func next() {
        switch focus {
        case .username: focus = passwordFocus
        case .password, .shownPassword: canSave ? submit() : (focus = nil)
        case .servicePort, nil: focus = nil
        case .some(let f): focus = Field(rawValue: f.rawValue + 1)
        }
    }

    private func submit() {
        focus = nil   // 收起鍵盤，才看得到測試結果
        Task { await save() }
    }

    private func load() {
        if case .edit(let c) = target {
            name = c.name; host = c.host; username = c.username
            port = c.port == Self.defaultPort ? "" : String(c.port)
            servicePort = c.servicePort.map { $0 == Self.defaultServicePort ? "" : String($0) } ?? ""
        }
    }

    private func save() async {
        // 整理輸入（去掉 http://、路徑、IPv6 中括號；帶 Port 時帶入網頁 Port 欄）
        let normalized = DVRHost.normalize(host)
        guard DVRHost.isValid(normalized.host) else {
            resultOK = false
            result = "主機名稱格式不正確：請輸入 IP（例如 192.168.1.100）或主機名稱（例如 mydvr.ddns.net）"
            return
        }
        host = normalized.host
        if let np = normalized.port { port = String(np) }
        guard let p = normalized.port ?? Self.portNumber(port, default: Self.defaultPort),
              let sp = Self.portNumber(servicePort, default: Self.defaultServicePort) else { return }
        testing = true
        result = nil
        defer { testing = false }

        var config: DeviceConfig
        switch target {
        case .new:
            config = DeviceConfig(name: name, host: host, port: p, username: username)
        case .edit(let c):
            config = c
            config.port = p
            config.username = username
        }
        config.host = normalized.host
        config.servicePort = sp == Self.defaultServicePort ? nil : sp
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        config.name = trimmed.isEmpty ? config.host : trimmed

        // 測試登入（用輸入的密碼；編輯時若未輸入則用鑰匙圈既有密碼）
        let pw = password
        let id = config.id
        let test = DVRConnection(host: config.host, port: p, username: config.username, servicePort: sp) {
            pw.isEmpty ? try KeychainStore.password(for: id) : pw
        }
        do {
            let chs = try await test.connect()
            let info = await test.info
            let detected = await test.detectedServicePort
            await test.disconnect()
            resultOK = true
            result = "連線成功：\(info?.model ?? "DVR")，\(chs.count) 個頻道"
            // 影像服務 Port 保持預設時，自動帶入 DVR 自己設定的 Port
            if config.servicePort == nil, let d = detected, d != Self.defaultServicePort {
                config.servicePort = d
                servicePort = String(d)
                result! += "；已自動帶入影像服務 Port \(d)"
            }
            if isNew {
                try store.add(config, password: pw)
            } else {
                try store.update(config, password: pw.isEmpty ? nil : pw)
            }
            try? await Task.sleep(for: .milliseconds(600))
            dismiss()
        } catch {
            resultOK = false
            result = "連線失敗：\(DeviceModel.describe(error))"
        }
    }
}
