import SwiftUI

/// iPhone 設定的儲存鍵（與 Mac 版的進階功能對應）
enum PhoneSettings {
    /// 顯示進階功能（主／子串流選擇）
    static let advancedFeatures = "phone.advancedFeatures"
    /// 進階功能：分割畫面改用流暢的子串流
    static let gridSubStream = "phone.gridSubStream"
    /// 進階功能：開啟 App 時直接進入的 DVR 或自訂畫面（ID）；空字串＝DVR 選擇器。只存在這台裝置，不同步
    static let startDevice = "phone.startDevice"

    /// 開啟 App 時要直接進入的 DVR 或自訂畫面；沒有設定、或進階功能沒開時為 nil
    static var startID: UUID? {
        let d = UserDefaults.standard
        guard d.bool(forKey: advancedFeatures) else { return nil }
        return d.string(forKey: startDevice).flatMap(UUID.init(uuidString:))
    }
}

/// 設定：與 Mac 版相同，一般不需要調整；即時影像一律用高畫質，網路慢時再到進階功能改用流暢的子串流
struct PhoneSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(PhoneStore.self) private var store
    @AppStorage(PhoneSettings.advancedFeatures) private var advanced = false
    @AppStorage(PhoneSettings.gridSubStream) private var gridSubStream = false
    @AppStorage(PhoneSettings.startDevice) private var startDevice = ""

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
                    Section {
                        Picker("初始畫面", selection: Binding(
                            get: { (store.devices.map(\.id) + store.customViews.map(\.id)).contains { $0.uuidString == startDevice } ? startDevice : "" },   // 已刪除的視為選擇器
                            set: { startDevice = $0 })) {
                            Text("DVR 選擇器").tag("")
                            ForEach(store.devices) { Text($0.config.name).tag($0.id.uuidString) }
                            if !store.customViews.isEmpty {
                                Section("自訂畫面") {
                                    ForEach(store.customViews) { Text($0.name).tag($0.id.uuidString) }
                                }
                            }
                        }
                    } footer: {
                        Text("開啟 App 時先顯示 DVR 選擇器，或直接進入選定的 DVR、自訂畫面。只套用在這台裝置；選定的項目被刪除時會回到選擇器。")
                    }
                }
                CloudSyncSection(cloud: store.sync)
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
