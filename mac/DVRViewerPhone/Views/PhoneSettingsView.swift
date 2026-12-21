import SwiftUI

/// iPhone 設定的儲存鍵（與 Mac 版的進階功能對應）
enum PhoneSettings {
    /// 顯示進階功能（主／子串流選擇）
    static let advancedFeatures = "phone.advancedFeatures"
    /// 進階功能：分割畫面改用流暢的子串流
    static let gridSubStream = "phone.gridSubStream"
}

/// 設定：與 Mac 版相同，一般不需要調整；即時影像一律用高畫質，網路慢時再到進階功能改用流暢的子串流
struct PhoneSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(PhoneStore.self) private var store
    @State private var confirmDelete = false
    @AppStorage(PhoneSettings.advancedFeatures) private var advanced = false
    @AppStorage(PhoneSettings.gridSubStream) private var gridSubStream = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("顯示進階功能", isOn: $advanced)
                } header: {
                    Text("進階功能")
                } footer: {
                    Text("一般不需要開啟：即時影像與回放一律用高畫質的主串流。開啟後可改用流暢的子串流（省流量），單一攝影機與回放畫面也會出現「流暢／高畫質」切換。")
                }
                if advanced {
                    Section {
                        Toggle("分割畫面使用流暢的子串流", isOn: $gridSubStream)
                    } footer: {
                        Text("用行動網路、網路較慢，或某台 DVR 經網際網路觀看時分割畫面變卡時開啟。")
                    }
                }
                Section {
                    Toggle("iCloud 同步", isOn: Binding(get: { store.sync.enabled }, set: { $0 ? store.sync.enable() : store.sync.disable() }))
                    if store.sync.enabled {
                        if let t = store.sync.lastReceived {
                            LabeledContent("上次收到更新") { Text(t, format: .dateTime.month().day().hour().minute()) }
                        }
                        Button("刪除 iCloud 上的資料…", role: .destructive) { confirmDelete = true }
                    }
                    if let n = store.sync.notice {
                        Label(n, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange)
                    }
                } header: {
                    Text("同步")
                } footer: {
                    Text("在登入同一個 Apple 帳號的 iPhone 之間同步 DVR 清單（名稱、位址、Port、帳號）。密碼經 iCloud 鑰匙圈同步，需在 iPhone「設定 → 你的名字 → iCloud → 密碼」開啟；沒開啟時，其他手機要自行輸入密碼。每支手機都要開啟這個開關。")
                }
                .confirmationDialog("刪除 iCloud 上的 DVR 設定與密碼？", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("刪除並停止同步", role: .destructive) { store.sync.deleteCloudData() }
                } message: {
                    Text("所有 iPhone 都會停止同步；各手機上已有的 DVR 會保留。")
                }
                Section("關於") {
                    LabeledContent("版本", value: Self.version)
                    Link("隱私權政策", destination: Self.privacyPolicy)
                }
            }
            .navigationTitle("設定")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    /// 內容在 docs/privacy/，由 GitHub Pages 發佈
    private static let privacyPolicy = URL(string: "https://doghsiao412.github.io/mac-dvr-viewer/privacy/")!

    private static var version: String {
        let info = Bundle.main.infoDictionary
        let v = info?["CFBundleShortVersionString"] as? String ?? "?"
        let b = info?["CFBundleVersion"] as? String ?? "?"
        return "\(v)（\(b)）"
    }
}
