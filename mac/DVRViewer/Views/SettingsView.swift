import SwiftUI

struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @ObservedObject var updater: UpdaterModel
    @AppStorage(AppStore.snapshotFolderKey) private var snapshotFolderPath = ""

    var body: some View {
        @Bindable var store = store
        TabView {
            Form {
                Section("進階功能") {
                    Toggle("顯示進階功能", isOn: $store.advancedFeatures)
                    Text("一般不需要開啟：即時影像一律用高畫質的主串流，回放與下載用錄影原始畫質。開啟後可改用流暢的子串流（省頻寬），也可在畫面右鍵選單與攝影機視窗逐支切換主／子串流。")
                        .font(.caption).foregroundStyle(.secondary)
                    if store.advancedFeatures {
                        Toggle("分割畫面使用流暢的子串流", isOn: $store.gridSubStream)
                        Text("網路較慢，或部分 DVR 經網際網路觀看時主串流幀率很低（約每秒 1 張），分割畫面變卡時開啟。")
                            .font(.caption).foregroundStyle(.secondary)
                        if store.gridSubStream {
                            Toggle("放大單一畫面時使用主串流", isOn: $store.useMainStreamWhenEnlarged)
                        }
                    }
                }
                Section {
                    Toggle("開啟時回到上次使用的畫面", isOn: $store.restoreLastPosition)
                } header: {
                    Text("啟動")
                } footer: {
                    Text(store.restoreLastPosition
                         ? "開啟 App 時回到上次看的畫面（即時影像或錄影回放、哪台 DVR、自訂畫面）。聲音一律從靜音開始。"
                         : "開啟 App 時一律顯示第一台 DVR 的即時影像。聲音一律從靜音開始。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("聲音") {
                    LabeledContent("音量") {
                        Slider(value: $store.volume, in: 0...1)
                    }
                    Text("即時畫面同時只有一個畫面出聲：滑鼠移到畫面上按喇叭圖示。回放只在 1× 播放時輸出聲音。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                CloudSyncSection(cloud: store.cloud)
                Section {
                    if let f = store.sync.folder {
                        LabeledContent("同步資料夾") {
                            Text(f.path(percentEncoded: false)).lineLimit(1).truncationMode(.middle)
                                .textSelection(.enabled)
                        }
                        HStack {
                            Button("立即同步") { store.sync.syncNow() }
                            Button("更換資料夾…") { store.sync.chooseFolder() }
                            Spacer()
                            Button("停止同步", role: .destructive) { store.sync.stopSync() }
                        }
                        if let e = store.sync.lastError {
                            Text(e).font(.caption).foregroundStyle(.red)
                        } else if let d = store.sync.lastSync {
                            Text("上次同步：\(d.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    } else {
                        Button("選擇同步資料夾…") { store.sync.chooseFolder() }
                    }
                } header: {
                    Text("用資料夾在多台 Mac 之間同步")
                } footer: {
                    Text("選一個 iCloud 雲碟、Google 雲端硬碟或 Dropbox 中的資料夾，其他 Mac 選同一個資料夾即可同步 DVR 清單、頻道名稱與順序、自訂畫面。密碼不會同步：在其他 Mac 第一次連線時，於 DVR 名稱上按右鍵 →「編輯…」輸入一次。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("更新") {
                    Toggle("自動檢查更新（開啟 App 時及每天）", isOn: $updater.automaticallyChecks)
                    HStack {
                        Text("目前版本 \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "-")")
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("立即檢查更新") { updater.checkForUpdates() }
                            .disabled(!updater.canCheckForUpdates)
                    }
                    if let d = updater.lastCheck {
                        Text("上次檢查：\(d.formatted(date: .abbreviated, time: .shortened))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Section {
                    LabeledContent("儲存位置") {
                        Text(snapshotPathText)
                            .textSelection(.enabled)
                            .lineLimit(1).truncationMode(.middle)
                            .help(AppStore.snapshotFolder.path(percentEncoded: false))
                    }
                    HStack {
                        Button("選擇…") { chooseSnapshotFolder() }
                        Button("在 Finder 中顯示") { NSWorkspace.shared.open(AppStore.snapshotFolder) }
                        if !snapshotFolderPath.isEmpty {
                            Spacer()
                            Button("還原預設") { snapshotFolderPath = "" }
                        }
                    }
                } header: {
                    Text("截圖")
                } footer: {
                    if snapshotFolderMissing {
                        Text("找不到自選的資料夾（外接硬碟可能沒接上），目前存到預設位置「圖片／DVR Viewer」。")
                            .foregroundStyle(.orange)
                    }
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("一般", systemImage: "gearshape") }

            Form {
                Section("安全性") {
                    Text("DVR 密碼只儲存在 macOS 鑰匙圈，不會寫入任何檔案。")
                    Text("NVMS-9000 類 DVR 以未加密的 HTTP 傳送登入資訊與影像。經網際網路連線時，建議透過 VPN。")
                        .foregroundStyle(.secondary)
                }
                Section("通訊方式") {
                    Text("直接連線 DVR 的網頁連接埠：HTTP XML（登入、頻道、錄影查詢）＋ WebSocket（即時與回放 H.265/H.264），以 VideoToolbox 硬體解碼。不經雲端、不需 SuperLive Plus。")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            .tabItem { Label("關於", systemImage: "info.circle") }
        }
        .frame(width: 560, height: 560)
    }

    // MARK: - 截圖資料夾

    /// 顯示用路徑（家目錄縮寫成 ~）
    private var snapshotPathText: String {
        _ = snapshotFolderPath   // 選擇或還原後重新整理
        let p = AppStore.snapshotFolder.path(percentEncoded: false)
        let home = FileManager.default.homeDirectoryForCurrentUser.path(percentEncoded: false)
        return p.hasPrefix(home) ? "~/" + p.dropFirst(home.count).drop(while: { $0 == "/" }) : p
    }

    private var snapshotFolderMissing: Bool {
        !snapshotFolderPath.isEmpty && AppStore.snapshotFolder.path(percentEncoded: false) != URL(fileURLWithPath: snapshotFolderPath, isDirectory: true).path(percentEncoded: false)
    }

    private func chooseSnapshotFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "選擇"
        panel.message = "選擇截圖要存放的資料夾"
        panel.directoryURL = AppStore.snapshotFolder
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if FileManager.default.isWritableFile(atPath: url.path(percentEncoded: false)) {
            snapshotFolderPath = url.path(percentEncoded: false)
        } else {
            store.showToast("無法寫入這個資料夾，請選擇其他位置")
        }
    }
}
