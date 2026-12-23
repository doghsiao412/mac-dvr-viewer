import DVRKit
import SwiftUI

struct TVSettingsView: View {
    @Environment(TVStore.self) private var store
    @AppStorage(TVSettings.capacity) private var capacity = 0
    @AppStorage(TVSettings.quality) private var quality = WallQuality.standard
    @AppStorage(TVSettings.aspect) private var aspect = VideoAspect.fit
    @AppStorage(TVSettings.labels) private var alwaysLabels = false
    @AppStorage(TVSettings.patrol) private var patrol = TVSettings.defaultPatrol
    @AppStorage(TVSettings.autoReturn) private var autoReturn = TVSettings.defaultAutoReturn
    @AppStorage(TVSettings.pixelShift) private var pixelShift = true
    @AppStorage(TVSettings.night) private var night = NightDimming.off
    @AppStorage(TVSettings.nightFrom) private var nightFrom = TVSettings.defaultNightFrom
    @AppStorage(TVSettings.nightTo) private var nightTo = TVSettings.defaultNightTo
    @AppStorage(TVSettings.openWall) private var openWall = true

    var body: some View {
        Form {
            Section {
                Picker("分割", selection: $capacity) {
                    Text("自動（依攝影機數量）").tag(0)
                    ForEach(WallLayout.capacities, id: \.self) { Text(WallLayout.title($0)).tag($0) }
                }
                Picker("畫質", selection: $quality) { ForEach(WallQuality.allCases, id: \.self) { Text($0.title).tag($0) } }
                Picker("畫面比例", selection: $aspect) { ForEach(VideoAspect.allCases) { Text($0.title).tag($0) } }
                Picker("自動輪播", selection: $patrol) {
                    Text("關閉").tag(0)
                    ForEach([10, 20, 30, 60, 120], id: \.self) { Text("每 \($0) 秒").tag($0) }
                }
                Toggle("一直顯示攝影機名稱", isOn: $alwaysLabels)
            } header: {
                Text("監控牆")
            } footer: {
                Text("畫面不順時，畫質可改成「自動」（大格子用高畫質，小格子用流暢的子串流）或「流暢」。Apple TV 過熱時會暫時改用子串流。攝影機超過一頁時才會輪播。")
            }
            Section {
                Toggle("開啟 App 時直接顯示監控牆", isOn: $openWall)
                Picker("沒有操作時回到監控牆", selection: $autoReturn) {
                    Text("關閉").tag(0)
                    ForEach([1, 5, 15, 30], id: \.self) { Text("\($0) 分鐘後").tag($0) }
                }
                Toggle("畫面微幅位移", isOn: $pixelShift)
                Picker("夜間調暗", selection: $night) { ForEach(NightDimming.allCases, id: \.self) { Text($0.title).tag($0) } }
                if night != .off {
                    hourPicker("開始", $nightFrom)
                    hourPicker("結束", $nightTo)
                }
            } header: {
                Text("長時間顯示")
            } footer: {
                Text("顯示監控牆時，Apple TV 不會進入螢幕保護程式或睡眠。畫面微幅位移每分鐘移動幾個像素，減少 OLED 電視烙印。電視本身的自動關機要在電視的設定裡關閉。")
            }
            CloudSyncSection(cloud: store.sync)
            Section("關於") { LabeledContent("版本", value: Self.version) }
        }
        .navigationTitle("設定")
    }

    private func hourPicker(_ title: String, _ value: Binding<Int>) -> some View {
        Picker(title, selection: value) { ForEach(0..<24, id: \.self) { Text(String(format: "%02d:00", $0)).tag($0) } }
    }

    private static var version: String {
        let i = Bundle.main.infoDictionary
        return "\(i?["CFBundleShortVersionString"] as? String ?? "?")（\(i?["CFBundleVersion"] as? String ?? "?")）"
    }
}
