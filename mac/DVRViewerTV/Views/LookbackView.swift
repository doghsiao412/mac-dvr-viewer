import DVRKit
import SwiftUI

/// 回看：從幾分鐘前開始播錄影，用按鈕前後跳。時間以 DVR 的時區顯示。
struct LookbackView: View {
    let ref: CameraRef
    var onInput: () -> Void
    /// 播完、暫停或失敗後很久沒有操作
    var onIdleReturn: () -> Void
    var onClose: () -> Void

    private enum Item: Hashable { case stage, play }

    @Environment(TVStore.self) private var store
    @AppStorage(TVSettings.autoReturn) private var autoReturn = TVSettings.defaultAutoReturn
    @AppStorage(TVSettings.sound) private var sound = false
    @AppStorage(TVSettings.aspect) private var aspect = VideoAspect.fit
    @State private var controller = PlaybackController()
    /// 連續按跳轉時先累積，停手後才真的跳
    @State private var target: Date?
    @State private var ranges: [DVRConnection.RecordRange] = []
    @State private var events: [Date] = []
    @State private var controls = true
    @State private var lastInput = Date()
    @State private var notice: String?
    @FocusState private var focus: Item?

    /// 剛錄的片段 DVR 可能還沒寫進硬碟
    private static let startBack: TimeInterval = 120, newest: TimeInterval = 10

    private var device: DeviceModel? { store.device(ref.deviceID) }
    private var zone: DVRTimeZone { device?.timeZone ?? .device }
    private var time: Date { target ?? controller.currentTime ?? Date() }
    private var day: Date { zone.startOfDay(for: time) }

    var body: some View {
        ZStack {
            Color.black
            VideoSurface(renderer: controller.renderer, aspect: aspect)
            status
            Button { input(); show() } label: { Color.clear.contentShape(.rect) }
                .buttonStyle(BareButtonStyle())
                .focusEffectDisabled()
                .focused($focus, equals: .stage)
                .disabled(controls)
                .onMoveCommand { _ in input(); show() }
                .accessibilityLabel("回看，按一下顯示控制")
            if controls { panel }
        }
        .animation(.easeInOut(duration: 0.25), value: controls)
        .onAppear {
            controller.setVolume(1)
            controller.setAudio(sound)
            if let device {
                controller.open(connection: device.connection, channelID: ref.channelID, mainStream: true, at: Date().addingTimeInterval(-Self.startBack))
            }
            focus = .play
        }
        .onDisappear { controller.stop() }
        .onExitCommand { input(); onClose() }
        .onPlayPauseCommand { input(); playPause() }
        .onChange(of: focus) { _, _ in input() }
        .task(id: lastInput) {
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            while !Task.isCancelled {
                // 載入可能超過 8 秒：等真的開始播放再收起
                if controls, controller.phase == .playing { controls = false; focus = .stage }
                // 沒有在播放又沒人操作：回到監控牆。正在播放時不打斷
                if autoReturn > 0, controller.phase != .playing, Date().timeIntervalSince(lastInput) > Double(autoReturn * 60) { onIdleReturn(); return }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .task(id: target) {
            guard let t = target else { return }
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            seek(t)
        }
        .task(id: day) { await loadDay(day) }
    }

    // MARK: - 畫面

    @ViewBuilder private var status: some View {
        switch controller.phase {
        case .playing, .paused, .idle: EmptyView()
        case .loading: ProgressView()
        case .ended: note("播放結束", "checkmark.circle")
        case .failed(let e): note(e, "exclamationmark.triangle")
        }
    }

    private func note(_ text: String, _ symbol: String) -> some View {
        Label(text, systemImage: symbol).font(.title3).foregroundStyle(.white)
            .padding(30).background(.black.opacity(0.6), in: .rect(cornerRadius: 24)).frame(maxWidth: 1200)
    }

    private var panel: some View {
        VStack(spacing: 26) {
            HStack(alignment: .firstTextBaseline, spacing: 24) {
                Text(device?.displayName(ref.channelID) ?? "").fontWeight(.semibold)
                Text(time, format: .dateTime.month().day().weekday().hour().minute().second().inZone(zone.timeZone(for: time))).monospacedDigit()
                if let n = notice ?? device?.timeZoneNotice { Text(n).font(.system(size: 24)) }
                Spacer()
                if controller.speed != 1 { Text("\(Int(controller.speed))×") }
            }
            .font(.system(size: 32)).foregroundStyle(.white)
            timeline
            HStack(spacing: 14) {
                key("前一天", "calendar.badge.minus") { jumpDay(forward: false) }
                key("上一個事件", "backward.end.fill") { jumpEvent(forward: false) }
                key("−10 分") { skip(-600) }
                key("−1 分") { skip(-60) }
                key("−10 秒") { skip(-10) }
                Button { input(); playPause() } label: {
                    Image(systemName: controller.phase == .playing || controller.phase == .loading ? "pause.fill" : "play.fill")
                }
                .accessibilityLabel(controller.phase == .playing ? "暫停" : "播放")
                .focused($focus, equals: .play)
                key("＋10 秒") { skip(10) }
                key("＋1 分") { skip(60) }
                key("＋10 分") { skip(600) }
                key("下一個事件", "forward.end.fill") { jumpEvent(forward: true) }
                key("後一天", "calendar.badge.plus") { jumpDay(forward: true) }
                key("播放速度", "gauge.with.needle") { controller.setSpeed([1: 2, 2: 4, 4: 8][controller.speed] ?? 1) }
            }
            .font(.system(size: 24))
        }
        .padding(.horizontal, 60).padding(.top, 120).padding(.bottom, 50)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.9)], startPoint: .top, endPoint: .bottom))
        .focusSection()
        .frame(maxHeight: .infinity, alignment: .bottom)
        .transition(.opacity)
    }

    private func key(_ title: String, _ symbol: String? = nil, action: @escaping () -> Void) -> some View {
        Button { input(); action() } label: {
            if let symbol { Image(systemName: symbol) } else { Text(title).fixedSize() }
        }
        .accessibilityLabel(title)
    }

    /// 一天的時間軸（只顯示位置，用按鈕跳轉）。與其他平台同一套畫法，放大兩倍給電視看
    private var timeline: some View {
        Canvas { ctx, size in
            ctx.scaleBy(x: 2, y: 2)
            let s = CGSize(width: size.width / 2, height: size.height / 2)
            TimelineStyle.draw(ctx, size: s, start: day, span: 86400, day: day, ranges: ranges, markers: events)
            let x = time.timeIntervalSince(day) / 86400 * s.width
            ctx.fill(Path(CGRect(x: x - 1, y: 10, width: 2, height: s.height - 10)), with: .color(TimelineStyle.playhead))
        }
        .frame(height: 84)
        .environment(\.colorScheme, .dark)
        .accessibilityHidden(true)
    }

    // MARK: - 操作

    private func input() { lastInput = Date(); notice = nil; onInput() }

    private func show() {
        controls = true
        Task { focus = .play }
    }

    private func playPause() {
        switch controller.phase {
        case .ended, .failed, .idle: seek(time)
        default: controller.togglePause()
        }
    }

    private func skip(_ s: TimeInterval) { go(time.addingTimeInterval(s)) }

    private func go(_ t: Date) { target = min(t, Date().addingTimeInterval(-Self.newest)) }

    private func seek(_ t: Date) {
        controller.seek(to: t)
        target = nil
    }

    private func jumpEvent(forward: Bool) {
        // 往前找時略過剛開始播的這個，才能連續往前跳
        let t = forward ? events.first { $0 > time.addingTimeInterval(1) } : events.last { $0 < time.addingTimeInterval(-5) }
        if let t { go(t) } else { notice = forward ? "這天後面沒有事件了" : "這天前面沒有事件了" }
    }

    private func jumpDay(forward: Bool) {
        guard let device else { return }
        let from = day, clock = time.timeIntervalSince(day)
        Task {
            let r = try? await device.connection.nearestRecordingDays(channelId: ref.channelID, around: from)
            if let d = forward ? r?.after : r?.before { go(d.addingTimeInterval(clock)) } else { notice = forward ? "後面沒有錄影了" : "前面沒有錄影了" }
        }
    }

    private func loadDay(_ d: Date) async {
        guard let device else { return }
        ranges = []
        events = []
        // 今天的錄影一直在增加：定時更新
        while !Task.isCancelled {
            let r = (try? await device.connection.recordRanges(channelId: ref.channelID, day: d)) ?? []
            let e = await device.connection.events(channelIds: [ref.channelID], day: d)
            guard !Task.isCancelled else { return }
            ranges = r
            events = e.map(\.start)
            guard zone.isSameDay(d, Date()) else { return }
            try? await Task.sleep(for: .seconds(60))
        }
    }
}
