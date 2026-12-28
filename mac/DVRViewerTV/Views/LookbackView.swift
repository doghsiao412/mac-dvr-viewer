import DVRKit
import SwiftUI

/// 回看：從幾分鐘前開始播錄影，用按鈕、時間軸或月曆選時間。時間以 DVR 的時區顯示。
struct LookbackView: View {
    let ref: CameraRef
    /// 從書籤來的：開始播放的時間
    var bookmark: Bookmark?
    /// 選了另一支攝影機的書籤
    var onOpen: (Bookmark) -> Void
    var onInput: () -> Void
    /// 播完、暫停或失敗後很久沒有操作
    var onIdleReturn: () -> Void
    var onClose: () -> Void

    private enum Item: Hashable { case stage, play, timeline, date, bookmark }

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
    @State private var noticeAt = Date.distantPast
    /// 手指正在時間軸上滑動：放開後才跳
    @State private var scrubbing = false
    @State private var picking = false
    @State private var listing = false
    /// 等當天的錄影範圍載入後，確認這個書籤的錄影還在
    @State private var checking: Bookmark?
    /// 時間軸放大倍數：1＝整天
    @State private var zoom: Double = 1
    /// 選到時間軸時按鈕全部停用，上下滑動才不會把選取框移走；按返回鍵離開時才放行
    @State private var leaving = false
    @FocusState private var focus: Item?

    /// 剛錄的片段 DVR 可能還沒寫進硬碟
    private static let startBack: TimeInterval = 120, newest: TimeInterval = 10
    /// 最細顯示 5 分鐘
    private static let maxZoom: Double = 288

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
            if controls { panel.disabled(picking || listing) }
            if picking { calendar }
            if listing { bookmarkList }
        }
        .animation(.easeInOut(duration: 0.25), value: controls)
        .animation(.easeInOut(duration: 0.2), value: picking)
        .animation(.easeInOut(duration: 0.2), value: listing)
        .onAppear {
            controller.setVolume(1)
            controller.setAudio(sound)
            if let device {
                controller.open(connection: device.connection, channelID: ref.channelID, mainStream: true, at: bookmark?.time ?? Date().addingTimeInterval(-Self.startBack))
            }
            checking = bookmark
            focus = .play
        }
        .onDisappear { controller.stop() }
        .onExitCommand { input(); if picking { closeCalendar() } else if listing { closeBookmarks() } else if focus == .timeline { leaveTimeline() } else { onClose() } }
        .onPlayPauseCommand { input(); playPause() }
        .onChange(of: sound) { _, on in controller.setAudio(on) }
        .onChange(of: focus) { _, _ in input(); leaving = false }
        .task(id: lastInput) {
            try? await Task.sleep(for: .seconds(8))
            guard !Task.isCancelled else { return }
            while !Task.isCancelled {
                // 載入可能超過 8 秒：等真的開始播放再收起
                if controls, !picking, !listing, !scrubbing, controller.phase == .playing { controls = false; focus = .stage }
                // 沒有在播放又沒人操作：回到監控牆。正在播放時不打斷
                if autoReturn > 0, controller.phase != .playing, Date().timeIntervalSince(lastInput) > Double(autoReturn * 60) { onIdleReturn(); return }
                try? await Task.sleep(for: .seconds(1))
            }
        }
        .task(id: target) {
            guard let t = target else { return }
            repeat { try? await Task.sleep(for: .milliseconds(500)) } while scrubbing && !Task.isCancelled
            guard !Task.isCancelled else { return }
            seek(t)
        }
        .task(id: day) { await loadDay(day) }
        .task { await check() }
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
                if focus == .timeline { Text("左右選時間，上下調整範圍：\(TimelineStyle.spanText(zoom: zoom))，按返回鍵離開").font(.system(size: 24)).foregroundStyle(.white.opacity(0.7)) }
                if controller.speed != 1 { Text("\(Int(controller.speed))×") }
            }
            .font(.system(size: 32)).foregroundStyle(.white)
            .padding(.bottom, focus == .timeline ? 64 : 0)   // 留位置給時間軸上的時間
            timeline
            HStack(spacing: 14) {
                Button { input(); picking = true } label: { Label("日期", systemImage: "calendar").fixedSize() }
                    .focused($focus, equals: .date)
                    .accessibilityLabel("選擇日期")
                Button { input(); listing = true } label: { Image(systemName: "bookmark") }
                    .focused($focus, equals: .bookmark)
                    .accessibilityLabel("書籤")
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
                key("播放速度", "gauge.with.needle") { controller.setSpeed([1: 2, 2: 4, 4: 8][controller.speed] ?? 1) }
                Button {
                    input()
                    sound.toggle()
                    if sound, controller.speed != 1 { tell("只有 1× 播放時有聲音") }
                } label: {
                    Image(systemName: sound ? "speaker.wave.2.fill" : "speaker.slash")   // 只放圖示：整列比安全範圍寬時，整個畫面會被擠到一邊
                }
                .accessibilityLabel(sound ? "關閉聲音" : "開啟聲音")
            }
            .font(.system(size: 24))
            .disabled(focus == .timeline && !leaving)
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

    /// 時間軸。與其他平台同一套畫法，放大兩倍給電視看；左右多留一點，兩端的時間才不會被切掉
    private var timeline: some View {
        let focused = focus == .timeline, edge: CGFloat = 40, span = self.span, start = windowStart
        return Button { input(); if let t = target { seek(t) } else { playPause() } } label: {
            Canvas { ctx, size in
                ctx.scaleBy(x: 2, y: 2)
                ctx.translateBy(x: edge / 2, y: 0)
                let s = CGSize(width: size.width / 2 - edge, height: size.height / 2)
                // 放大後左緣外會多畫一小段刻度，要切掉；停在 00:00 時不切，時間才完整
                if start > day { ctx.clip(to: Path(CGRect(x: 0, y: 0, width: s.width + edge / 2, height: s.height))) }
                TimelineStyle.draw(ctx, size: s, start: start, span: span, day: day, ranges: ranges, markers: events, bookmarks: store.bookmarks.times(of: ref))
                let x = position * s.width
                ctx.fill(Path(CGRect(x: x - (focused ? 1.5 : 1), y: 10, width: focused ? 3 : 2, height: s.height - 10)), with: .color(focused ? .white : TimelineStyle.playhead))
                if focused { ctx.fill(Path(ellipseIn: CGRect(x: x - 5, y: 8, width: 10, height: 10)), with: .color(.white)) }
            }
            .frame(height: focused ? 104 : 84)
            .padding(.horizontal, -edge)
        }
        .buttonStyle(BareButtonStyle())
        .focusEffectDisabled()
        .focused($focus, equals: .timeline)
        .overlay {
            GeometryReader { g in
                if focused {
                    Text(TimelineStyle.tickLabel(time.timeIntervalSince(day), step: 1))   // 24 小時制，和刻度一致
                        .font(.system(size: 40, weight: .semibold)).monospacedDigit().foregroundStyle(.black).fixedSize()
                        .padding(.horizontal, 22).padding(.vertical, 8).background(.white, in: .capsule)
                        .position(x: min(max(position * g.size.width, 150), g.size.width - 150), y: -44)
                }
            }
        }
        .background(RemoteScrub(enabled: focused && !picking && !listing, span: span, onScrub: scrub, onZoom: adjustZoom) { input(); scrubbing = $0 })
        .animation(.easeOut(duration: 0.15), value: focused)
        .environment(\.colorScheme, .dark)
        .accessibilityLabel("時間軸")
        .accessibilityValue(Text(time, format: .dateTime.hour().minute().inZone(zone.timeZone(for: time))))
    }

    /// 時間軸顯示幾秒
    private var span: TimeInterval { RemoteScrub.day / zoom }

    /// 時間軸左緣：目前時間在中間，靠近一天的頭尾時停在邊緣
    private var windowStart: Date {
        day.addingTimeInterval(min(max(time.timeIntervalSince(day) - span / 2, 0), RemoteScrub.day - span))
    }

    /// 目前時間在時間軸上的位置（0～1）
    private var position: Double { time.timeIntervalSince(windowStart) / span }

    private var calendar: some View {
        RecordingCalendar(zone: zone, selected: day, load: {
            guard let device else { return [] }
            let z = zone
            return try await device.connection.datesWithRecordings(channelId: ref.channelID).compactMap { z.startOfDay(fromLocalDate: $0) }
        }, onInput: input) { d in
            // 換日後停在同一個時刻
            go(d.addingTimeInterval(time.timeIntervalSince(day)))
            closeCalendar()
        }
        .transition(.opacity)
    }

    private var bookmarkList: some View {
        BookmarkPanel(timeText: time.formatted(.dateTime.hour().minute().second().inZone(zone.timeZone(for: time))),
                      onAdd: {
                          let r = store.bookmarks.add(ref, at: time)
                          closeBookmarks()
                          input()
                          tell(store.message(r))
                      }, onSelect: { b in
                          closeBookmarks()
                          input()
                          guard b.camera == ref else { onOpen(b); return }
                          checking = b
                          go(b.time)
                          Task { await check() }
                      }, onInput: input)
            .transition(.opacity)
    }

    private func closeBookmarks() {
        listing = false
        Task { focus = .bookmark }
    }

    /// 書籤的錄影已被 DVR 覆寫：提示，並改播當天之後最近的一段
    private func check() async {
        guard let b = checking, let device else { return }
        let r = try? await device.connection.recordRanges(channelId: ref.channelID, day: zone.startOfDay(for: b.time))
        guard let r, checking?.id == b.id else { return }
        checking = nil
        guard !b.isCovered(by: r) else { return }
        tell(Bookmark.missingText)
        if let next = r.first(where: { $0.start > b.time }) { go(next.start) }
    }

    private func closeCalendar() {
        picking = false
        Task { focus = .date }
    }

    // MARK: - 操作

    private func input() {
        lastInput = Date()
        // 關閉面板後焦點會移回按鈕，也算一次操作：剛顯示的提示不要馬上被清掉
        if Date().timeIntervalSince(noticeAt) > 1 { notice = nil }
        onInput()
    }

    private func tell(_ text: String) {
        notice = text
        noticeAt = Date()
    }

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
        if let t { go(t) } else { tell(forward ? "這天後面沒有事件了" : "這天前面沒有事件了") }
    }

    /// 在時間軸上移動：只在當天之內，換日用月曆
    private func scrub(_ seconds: TimeInterval) {
        input()
        let d = day
        go(min(max(time.addingTimeInterval(seconds), d), zone.day(d, adding: 1).addingTimeInterval(-1)))
    }

    private func adjustZoom(_ factor: Double) {
        input()
        let z = min(max(zoom * factor, 1), Self.maxZoom)
        zoom = z < 1.03 ? 1 : z
    }

    /// 在時間軸按返回鍵：先回到按鈕，不離開回看
    private func leaveTimeline() {
        leaving = true
        Task { focus = .play }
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
