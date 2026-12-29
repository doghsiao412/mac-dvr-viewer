import DVRKit
import SwiftUI

/// 設定要下載的錄影範圍。按「開始下載」就關閉，下載在「下載項目」（`DownloadLibrary`）裡繼續。
struct ExportSheet: View {
    let device: DeviceModel
    let channelID: String
    let initialStart: Date
    /// 時間軸上標示的段落：直接用這個範圍，不再選長度
    var marked: ClosedRange<Date>?
    let mainStream: Bool
    /// 目前播放的位置（用說的選時段以它為準）；還沒開始播放時為 nil
    let voiceNow: Date?
    let hasRecording: (SpokenRange.Match) -> Bool
    /// 開始（true）與結束收音：回放要先暫停並關掉聲音
    let onVoice: (Bool) -> Void
    /// 用說的選好時段：時間軸也標出來
    let onPick: (SpokenRange.Match) -> Void
    /// 已加入下載
    let onStart: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(DownloadLibrary.self) private var library
    @State private var start = Date()
    /// 時間以 DVR 的時區顯示與輸入（與回放畫面一致）
    private var tz: TimeZone { device.timeZone.timeZone(for: start) }
    @State private var seconds: Int = 60
    @State private var highQuality = false
    @State private var includeAudio = true
    @State private var loaded = false
    @State private var showVoice = false

    private let lengths = [30, 60, 120, 300, 600, 1800, 3600]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("攝影機", value: device.displayName(channelID))
                    if let marked {
                        LabeledContent("段落", value: "\(Self.time(marked.lowerBound, tz)) – \(Self.time(marked.upperBound, tz))")
                        LabeledContent("長度", value: DownloadItem.durationText(marked.upperBound.timeIntervalSince(marked.lowerBound)))
                    } else {
                        DatePicker("開始時間", selection: $start, displayedComponents: [.date, .hourAndMinute])
                            .environment(\.timeZone, tz)   // 以 DVR 時區輸入
                        Picker("長度", selection: $seconds) {
                            ForEach(lengths, id: \.self) { Text(Self.lengthText($0)).tag($0) }
                        }
                        .pickerStyle(.navigationLink)   // 不用浮動選單：後面的回放在播放時，選單的項目常常點了沒反應
                    }
                    Button { onVoice(true); showVoice = true } label: { Label("用說的選時段", systemImage: "mic") }
                        .disabled(voiceNow == nil)
                } footer: {
                    if let marked {
                        if marked.upperBound.timeIntervalSince(marked.lowerBound) > 3600 {
                            Text("段落較長，下載需要一些時間。")
                        }
                    } else {
                        Text("\(start, format: .dateTime.hour().minute().second().inZone(tz)) – \(start.addingTimeInterval(TimeInterval(seconds)), format: .dateTime.hour().minute().second().inZone(tz))")
                    }
                }
                Section {
                    Picker("畫質", selection: $highQuality) {
                        Text("流暢（檔案較小）").tag(false)
                        Text("高畫質").tag(true)
                    }
                    .pickerStyle(.navigationLink)
                    Toggle("包含聲音", isOn: $includeAudio)
                } footer: {
                    Text("直接儲存 DVR 原始影像，不重新壓縮；沒有錄影的空檔會自動略過。\n\n下載時可以繼續看其他畫面，完成後到「下載項目」分頁播放、分享或存到「照片」。")
                }
            }
            .navigationTitle("下載錄影")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("關閉", role: .cancel) { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("開始下載") { begin() }
                }
            }
        }
        .sheet(isPresented: $showVoice, onDismiss: { onVoice(false) }) {
            if let voiceNow {
                VoiceRangeSheet(now: voiceNow, timeZone: tz, hasRecording: hasRecording) { m in
                    start = m.start
                    onPick(m)
                }
            }
        }
        .onAppear {
            guard !loaded else { return }   // 畫面重新出現時保留已改的設定
            loaded = true
            start = marked?.lowerBound ?? initialStart
            highQuality = mainStream
        }
    }

    private func begin() {
        let name = device.displayName(channelID)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = tz   // 檔名時間與錄影畫面上的時間一致（DVR 時區）
        f.dateFormat = "yyyyMMdd_HHmmss"
        let safe = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        library.add(DownloadItem(
            camera: CameraRef(deviceID: device.id, channelID: channelID), cameraName: name, deviceName: device.config.name,
            start: start, end: marked?.upperBound ?? start.addingTimeInterval(TimeInterval(seconds)), utcOffset: tz.secondsFromGMT(for: start),
            mainStream: highQuality, includeAudio: includeAudio, fileName: "\(safe)_\(f.string(from: start)).mp4"))
        onStart()
        dismiss()
    }

    private static func time(_ d: Date, _ tz: TimeZone) -> String {
        d.formatted(.dateTime.hour().minute().second().inZone(tz))
    }

    private static func lengthText(_ s: Int) -> String { s < 60 ? "\(s) 秒" : s == 3600 ? "1 小時" : "\(s / 60) 分鐘" }
}
