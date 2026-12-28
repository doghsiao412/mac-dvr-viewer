import SwiftUI

/// 設定頁的「iCloud 同步」（Mac、iPhone 與 Apple TV 共用）
struct CloudSyncSection: View {
    let cloud: CloudSync
    @State private var confirmDelete = false
    /// 剛按過「立即同步」：停用幾秒，連續寫入會被 iCloud 限制
    @State private var cooling = false

    #if os(macOS)
    private static let passwordPath = "「系統設定 → 你的名字 → iCloud → 密碼」"
    #else
    private static let passwordPath = "「設定 → 你的名字 → iCloud → 密碼」"
    #endif

    private static var explanation: String {
        #if os(tvOS)
        "從登入同一個 Apple 帳號的 iPhone、iPad 與 Mac 帶入 DVR 清單、自訂畫面與錄影書籤，之後的修改也會互相同步。Apple TV 不支援 iCloud 鑰匙圈，每台 DVR 的密碼要在這台 Apple TV 輸入一次。"
        #else
        "在登入同一個 Apple 帳號的 iPhone、iPad、Mac 與 Apple TV 之間同步 DVR 清單（名稱、位址、Port、帳號、頻道名稱與順序）、自訂畫面與錄影書籤。每台裝置都要開啟這個開關。密碼經 iCloud 鑰匙圈同步，需在\(passwordPath)開啟；沒開啟時，其他裝置要自行輸入密碼（Apple TV 一律要自行輸入）。"
        #endif
    }

    var body: some View {
        Section {
            Toggle("iCloud 同步", isOn: Binding(get: { cloud.enabled }, set: { $0 ? cloud.enable() : cloud.disable() }))
                .disabled(!CloudSync.available)
            if !CloudSync.available {
                Text("這個版本沒有 iCloud 權限（自行編譯或除錯版）。").font(.footnote).foregroundStyle(.secondary)
            }
            if cloud.enabled {
                Button("立即同步") {
                    cloud.syncNow()
                    cooling = true
                    Task { try? await Task.sleep(for: .seconds(5)); cooling = false }
                }
                .disabled(cooling)
                if let r = cloud.requested {
                    Label(r.ok ? "已交給 iCloud 同步（\(r.at.formatted(date: .omitted, time: .standard))），其他裝置通常幾分鐘內收到。" : "目前無法同步，請確認已登入 iCloud。",
                          systemImage: r.ok ? "checkmark.circle" : "exclamationmark.triangle.fill")
                        .font(.footnote).foregroundStyle(r.ok ? Color.secondary : .orange)
                }
                if let t = cloud.lastReceived {
                    LabeledContent("上次收到更新") { Text(t, format: .dateTime.month().day().hour().minute()) }
                }
                Button("刪除 iCloud 上的資料…", role: .destructive) { confirmDelete = true }
            }
            if let n = cloud.notice {
                Label(n, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.orange)
            }
        } header: {
            Text("iCloud 同步")
        } footer: {
            Text(Self.explanation)
                #if os(macOS)
                .font(.caption).foregroundStyle(.secondary)
                #endif
        }
        .confirmationDialog("刪除 iCloud 上的 DVR 設定與密碼？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("刪除並停止同步", role: .destructive) { cloud.deleteCloudData() }
        } message: {
            Text("所有裝置都會停止同步；各裝置上已有的 DVR、自訂畫面與書籤會保留。")
        }
    }
}
