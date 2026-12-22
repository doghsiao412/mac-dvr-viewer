import SwiftUI

/// 設定頁的「iCloud 同步」（Mac 與 iPhone 共用）
struct CloudSyncSection: View {
    let cloud: CloudSync
    @State private var confirmDelete = false

    #if os(macOS)
    private static let passwordPath = "「系統設定 → 你的名字 → iCloud → 密碼」"
    #else
    private static let passwordPath = "「設定 → 你的名字 → iCloud → 密碼」"
    #endif

    var body: some View {
        Section {
            Toggle("iCloud 同步", isOn: Binding(get: { cloud.enabled }, set: { $0 ? cloud.enable() : cloud.disable() }))
                .disabled(!CloudSync.available)
            if !CloudSync.available {
                Text("這個版本沒有 iCloud 權限（自行編譯或除錯版）。").font(.footnote).foregroundStyle(.secondary)
            }
            if cloud.enabled {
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
            Text("在登入同一個 Apple 帳號的 iPhone、iPad 與 Mac 之間同步 DVR 清單（名稱、位址、Port、帳號、頻道名稱與順序）與自訂畫面。每台裝置都要開啟這個開關。密碼經 iCloud 鑰匙圈同步，需在\(Self.passwordPath)開啟；沒開啟時，其他裝置要自行輸入密碼。")
                #if os(macOS)
                .font(.caption).foregroundStyle(.secondary)
                #endif
        }
        .confirmationDialog("刪除 iCloud 上的 DVR 設定與密碼？", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("刪除並停止同步", role: .destructive) { cloud.deleteCloudData() }
        } message: {
            Text("所有裝置都會停止同步；各裝置上已有的 DVR 與自訂畫面會保留。")
        }
    }
}
