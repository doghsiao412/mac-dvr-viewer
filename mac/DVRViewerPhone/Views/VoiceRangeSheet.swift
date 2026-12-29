import AVFoundation
import DVRKit
import SwiftUI

/// 用說的（或打字）選要下載的時段，從下載畫面打開。選好的時段帶回下載畫面，按「開始下載」才下載。
struct VoiceRangeSheet: View {
    /// 目前播放的位置：「剛剛」「這裡」和沒說上午下午時都以它為準
    let now: Date
    let timeZone: TimeZone
    let hasRecording: (SpokenRange.Match) -> Bool
    let onPick: (SpokenRange.Match) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var listener = VoiceListener()
    @State private var text = ""
    /// 每次加一就重新開始聽
    @State private var attempt = 0
    @FocusState private var typing: Bool

    private var listening: Bool { listener.state == .listening }

    private var result: Result<SpokenRange.Match, SpokenRange.Failure>? {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        do throws(SpokenRange.Failure) {
            return .success(try SpokenRange.parse(text, now: now, timeZone: timeZone))
        } catch { return .failure(error) }
    }

    private var match: SpokenRange.Match? {
        guard case .success(let m) = result, hasRecording(m) else { return nil }
        return m
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    status
                    TextField("例如：三點五分到三點八分", text: $text, axis: .vertical)
                        .font(.title3)
                        .lineLimit(1...3)
                        .focused($typing)
                        .submitLabel(.done)
                        .onChange(of: text) { _, t in   // 多行欄位按「完成」會輸入換行
                            guard t.contains(where: \.isNewline) else { return }
                            text = t.filter { !$0.isNewline }
                            typing = false
                            if let match { pick(match) }
                        }
                    outcome
                } footer: {
                    Text("以目前播放的 \(Self.time(now, timeZone)) 為準。選好後回到下載畫面，按「開始下載」才會下載。語音只在這台裝置上辨識，不會上傳或保存。")
                }
                Section("可以這樣說") {
                    ForEach(["三點五分到三點八分", "剛剛那三十秒", "從這裡往後兩分鐘", "三點四十四分前後一分鐘"], id: \.self) {
                        Text($0).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("用說的選時段")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消", role: .cancel) { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(match != nil && match?.end == nil ? "設為起點" : "使用這段") { if let match { pick(match) } }
                        .disabled(match == nil)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .task(id: attempt) { await listener.run() }
        .onChange(of: listener.text) { _, t in if !typing, !t.isEmpty { text = t } }
        .onChange(of: typing) { _, on in if on { listener.finish() } }   // 改用打字：不再聽，免得蓋掉
        .onChange(of: scenePhase) { _, p in if p == .background { listener.finish() } }
        .onReceive(NotificationCenter.default.publisher(for: AVAudioSession.interruptionNotification).receive(on: RunLoop.main)) { _ in listener.interrupted() }
        .onReceive(NotificationCenter.default.publisher(for: .AVAudioEngineConfigurationChange).receive(on: RunLoop.main)) { _ in listener.interrupted() }
        // 說完停頓 1.5 秒：直接標出來。只聽到一個時間時不自動套用（可能還要說「到…」）
        .task(id: Pause(text: listener.text, listening: listening)) {
            guard listening else { return }
            let spoken = !listener.text.isEmpty
            try? await Task.sleep(for: .seconds(spoken ? 1.5 : 15))
            guard !Task.isCancelled else { return }
            if spoken, let match, match.end != nil { pick(match); return }
            // 聽不懂、或一直沒說話：再等一下就停止收音
            if spoken { try? await Task.sleep(for: .seconds(2.5)) }
            if !Task.isCancelled { listener.finish() }
        }
        .onDisappear { listener.stopCapture() }
    }

    private func pick(_ m: SpokenRange.Match) {
        listener.stopCapture()
        onPick(m)
        dismiss()
    }

    @ViewBuilder private var status: some View {
        switch listener.state {
        case .preparing(let s):
            HStack(spacing: 8) { ProgressView(); Text(s).foregroundStyle(.secondary) }
        case .listening:
            Label("請說出要下載的時段", systemImage: "waveform")
                .symbolEffect(.variableColor.iterative, isActive: true)
                .foregroundStyle(.tint)
        case .idle:
            Button { retry() } label: { Label("再說一次", systemImage: "mic") }
        case .unavailable(let s, let settings):
            Label(s, systemImage: "mic.slash").foregroundStyle(.secondary)
            if settings {
                Button("打開設定") { if let u = URL(string: UIApplication.openSettingsURLString) { openURL(u) } }
            }
        }
    }

    @ViewBuilder private var outcome: some View {
        switch result {
        case nil: EmptyView()
        case .success(let m) where !hasRecording(m):
            Label("這段時間沒有錄影：\(Self.describe(m, timeZone))", systemImage: "exclamationmark.triangle").foregroundStyle(.secondary)
        case .success(let m):
            Label(Self.describe(m, timeZone), systemImage: "timeline.selection").fontWeight(.semibold)
        case .failure(let e):
            // 還在說的時候句子不完整，先不顯示聽不懂
            if !listening { Label(e.description, systemImage: "questionmark.circle").foregroundStyle(.secondary) }
        }
    }

    private func retry() {
        typing = false
        text = ""
        attempt += 1
    }

    static func describe(_ m: SpokenRange.Match, _ tz: TimeZone) -> String {
        guard let end = m.end else { return "起點 \(time(m.start, tz))" }
        return "\(time(m.start, tz)) – \(time(end, tz))（\(DownloadItem.durationText(end.timeIntervalSince(m.start)))）"
    }

    private static func time(_ d: Date, _ tz: TimeZone) -> String { d.formatted(.dateTime.hour().minute().second().inZone(tz)) }

    private struct Pause: Hashable { let text: String; let listening: Bool }
}
