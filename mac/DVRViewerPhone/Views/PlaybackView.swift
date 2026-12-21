import DVRKit
import SwiftUI

/// 單一頻道錄影回放。直放：影像在上、時間軸與控制在下；橫放：影像全螢幕，點一下顯示／隱藏控制。
struct PlaybackView: View {
    let device: DeviceModel
    /// 目前回放的頻道（左右滑影像可切換，從同一個時間接著播）
    @State private var channelID: String
    /// 已載入錄影範圍的頻道（換頻道時，接續的時間若沒有錄影就跳到下一段）
    @State private var loadedChannel: String?

    init(device: DeviceModel, channelID: String) {
        self.device = device
        _channelID = State(initialValue: channelID)
    }

    @State private var controller = PlaybackController()
    @State private var day = DVRTimeZone.device.today
    /// `day` 是以哪個時區算出的（換成 DVR 時區時保留日曆上的日期）
    @State private var dayZone = DVRTimeZone.device
    @State private var ranges: [DVRConnection.RecordRange] = []
    @State private var loadingRanges = false
    @State private var rangeError: String?
    @State private var nearby: (before: Date?, after: Date?) = (nil, nil)
    @State private var zoom: Double = 6   // 預設顯示 4 小時
    @State private var events: [DVRConnection.RecordEvent] = []
    @State private var loadingEvents = false
    @State private var sheet: SheetKind?
    @State private var showStarted = false
    @State private var showControls = true
    /// 旁白開啟時控制列一律顯示（點一下畫面的手勢旁白使用者找不到）
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    /// 進階功能開啟時，使用者選的畫質（預設高畫質）；未開啟一律高畫質
    @AppStorage("phone.playback.mainStream") private var mainStream = true
    @AppStorage(PhoneSettings.advancedFeatures) private var advanced = false
    private var useMain: Bool { !advanced || mainStream }
    /// 已載入錄影範圍的日期（同一天重新載入時，從原本播放的時間接著播）
    @State private var loadedDay: Date?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.verticalSizeClass) private var vSize
    @Environment(\.horizontalSizeClass) private var hSize
    @Environment(\.phoneNav) private var nav
    /// 橫向滿版：影像底部的時間軸列（播放中會自動收起）
    @State private var barVisible = true
    @State private var scrubbing = false
    /// 影像兩側有黑邊放按鈕（按鈕不擋畫面，時間軸收起時可以留著）
    @State private var sideSpaceForButtons = true
    /// 每次跳轉加一，讓自動收起重新計時
    @State private var seekCount = 0
    /// 摺疊／展開換版面後，第一次載入要接著播的時間
    @State private var initialResume: Date?
    /// 播放跨過午夜、日期自動換過去時設定：重新載入當天錄影範圍但不中斷播放
    @State private var followedDay: Date?

    private let speeds: [Double] = [0.5, 1, 2, 4, 8, 16]
    /// 影像全螢幕的版面：手機橫放，或按了「全畫面」
    private var landscape: Bool { vSize == .compact || fullScreen }
    private var fullScreen: Bool { nav?.fullScreen ?? false }
    /// 全畫面且寬高都充裕（iPhone Duo 展開內螢幕）：控制列放在影像下方，不蓋住畫面。
    /// 只看系統的寬高類別，不看量到的尺寸：尺寸在轉場途中會變，版面來回切換會讓影像圖層留在被移除的畫面上（黑畫面）
    private var controlsBelow: Bool { fullScreen && hSize == .regular && vSize != .compact }

    /// 手機橫向滿版：影像用滿高度，按鈕在兩側黑邊
    private var cinema: Bool { landscape && !controlsBelow }
    private var sideInset: CGFloat { hSize == .regular ? 16 : 0 }
    private var cinemaTitle: String {
        "\(device.displayName(channelID))・\(day.formatted(.dateTime.month().day().weekday().inZone(tz)))"
    }

    /// 畫面大小（判斷寬螢幕，例如 iPhone Duo 展開）
    @State private var size: CGSize = .zero
    /// 寬螢幕但不是一般手機橫放：影像放最大，控制項併成兩列
    private var wide: Bool { !landscape && size.width > size.height * 1.15 }
    /// 直放時影像與控制項之外還剩約 110 pt 以上（約 2 筆事件）（例如 iPhone Duo 外螢幕），事件清單直接列在下方
    private var inlineEvents: Bool {
        !landscape && !wide && size.height - (size.width - sideInset * 2) * 9 / 16 - 230 > 110
    }
    private var isToday: Bool { day == zone.today }
    /// 日期、時間軸、時間顯示都以 DVR 的時區為準（與錄影畫面上的時間一致）
    private var zone: DVRTimeZone { device.timeZone }
    private var tz: TimeZone { zone.timeZone(for: day) }

    /// DVR 時區與這支 iPhone 不同時的提示
    @ViewBuilder private var zoneNotice: some View {
        if let n = device.timeZoneNotice {
            Label(n, systemImage: "globe.asia.australia")
                .font(.caption2).foregroundStyle(.secondary)
                .accessibilityLabel("\(n)：回放的日期、時間軸與事件時間都以 DVR 的時區為準")
        }
    }

    enum SheetKind: String, Identifiable {
        case events, export, library
        var id: String { rawValue }
    }

    var body: some View {
        Group {
            if cinema {
                CinemaLayout(showButtons: showControls || voiceOver, showBar: barVisible || voiceOver,
                             title: cinemaTitle, sideSpace: $sideSpaceForButtons) {
                    let show = !barVisible
                    withAnimation(.snappy) { showControls = show; barVisible = show }
                } video: { video(badgeInset: $0) } leadingTop: {
                    Button { leaveCinema() } label: {
                        CinemaButtonLabel(title: fullScreen ? "結束全畫面" : "返回",
                                          systemImage: fullScreen ? "arrow.down.right.and.arrow.up.left" : "chevron.left")
                    }
                } leadingBottom: {
                    speedMenu.foregroundStyle(.white).cinemaButton()
                } trailingTop: {
                    Button { sheet = .events } label: { CinemaButtonLabel(title: "事件", systemImage: "list.bullet.rectangle") }
                    Button { sheet = .export } label: { CinemaButtonLabel(title: "下載", systemImage: "square.and.arrow.down") }
                        .disabled(ranges.isEmpty)
                } trailingBottom: {
                    Button { controller.setAudio(!controller.audioOn) } label: {
                        CinemaButtonLabel(title: controller.audioOn ? "關閉聲音" : "開啟聲音",
                                          systemImage: controller.audioOn ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    }
                } bar: {
                    HStack(spacing: 2) {
                        skipBack
                        Button { togglePlay() } label: {
                            Image(systemName: playing ? "pause.fill" : "play.fill").font(.title2).frame(width: 48, height: 44).contentShape(.rect)
                        }
                        .accessibilityLabel(playing ? "暫停" : "播放")
                        .keyboardShortcut(.space, modifiers: [])
                        skipForward
                        PhoneTimeline(day: day, timeZone: tz, ranges: ranges, current: controller.currentTime,
                                      markers: events.filter { $0.source == .log }.map(\.start), zoom: $zoom,
                                      compact: true, onInteracting: { scrubbing = $0 }) { startOrSeek($0) }
                            .padding(.horizontal, 6)
                        timeText(.footnote).lineLimit(1).fixedSize()
                    }
                    .disabled(ranges.isEmpty)
                }
                .buttonStyle(.plain)
                // 播放中 4 秒沒有操作：收起蓋在影像上的時間軸（兩側按鈕不擋畫面，留著）
                .task(id: AutoHide(visible: barVisible, playing: controller.phase == .playing, scrubbing: scrubbing,
                                   sheet: sheet != nil, action: controller.speed, seek: seekCount)) {
                    guard barVisible, controller.phase == .playing, !scrubbing, sheet == nil, !voiceOver else { return }
                    try? await Task.sleep(for: .seconds(4))
                    guard !Task.isCancelled else { return }
                    withAnimation(.snappy) {
                        barVisible = false
                        if !sideSpaceForButtons { showControls = false }
                    }
                }
            } else if landscape {
                // 全畫面但影像下方有空間（iPhone Duo 展開）：控制列放影像下方
                // （黑底要延伸到安全區域外並和內容同一層：右側欄的「結束全畫面」按鈕在安全區域外，才收得到觸控）
                ZStack {
                    Color.black.ignoresSafeArea()
                    VStack(spacing: 0) {
                        video().frame(maxWidth: .infinity, maxHeight: .infinity)
                        if showControls || voiceOver {
                            VStack(spacing: 6) {
                                timeline
                                transport(onGlass: true)
                            }
                            .padding(.horizontal)
                            .padding(.vertical, 8)
                            .environment(\.colorScheme, .dark)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                }
                .contentShape(.rect)
                .onTapGesture { withAnimation { showControls.toggle() } }
                .toolbarVisibility(.hidden, for: .navigationBar)
                .statusBarHidden()
                .fullScreenExitButton(visible: showControls || voiceOver) {
                    withAnimation(.snappy) { nav?.fullScreen = false }
                }
                .persistentSystemOverlays(.hidden)
            } else if wide {
                VStack(spacing: 8) {
                    video()
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .background(.black)
                        .clipShape(.rect(cornerRadius: 12))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    timeline
                    HStack(spacing: 8) {
                        dayBar.frame(maxWidth: 300)
                        Spacer()
                        skipBack
                        playButton()
                        skipForward
                        Spacer()
                        HStack(spacing: 4) {
                            timeText.font(.headline.monospacedDigit())
                            speedMenu
                            audioButton
                        }
                        .frame(maxWidth: 300, alignment: .trailing)
                    }
                    .disabled(ranges.isEmpty)
                    zoneNotice
                }
                .padding(.horizontal)
                .padding(.bottom, 4)
            } else {
                VStack(spacing: 8) {
                    video()
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .background(.black)
                        .clipShape(.rect(cornerRadius: hSize == .regular ? 12 : 0))
                        .padding(.horizontal, sideInset)   // 手機直放：影像貼齊左右邊緣
                        .layoutPriority(1)   // 下方清單不可擠壓影像
                    timeline.padding(.horizontal)
                    transport().padding(.horizontal)
                    HStack(spacing: 0) {
                        dayControls
                        Spacer()
                        timeText.font(.headline.monospacedDigit())
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .padding(.horizontal)
                    zoneNotice.padding(.horizontal)
                    if inlineEvents {
                        eventList
                    } else {
                        Spacer()
                    }
                }
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .navigationTitle(device.displayName(channelID))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if vSize != .compact {   // 手機橫放本來就是全畫面
                ToolbarItem(placement: .topBarTrailing) {
                    Button { enterFullScreen() } label: {
                        Label("全畫面", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                }
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !inlineEvents {
                    Button { sheet = .events } label: { Label("事件", systemImage: "list.bullet.rectangle") }
                }
                Button { sheet = .export } label: { Label("下載", systemImage: "square.and.arrow.down") }
                    .disabled(ranges.isEmpty)
            }
        }
        .sheet(item: $sheet) { kind in
            switch kind {
            case .events:
                EventsSheet(events: events, loading: loadingEvents, current: controller.currentTime, timeZone: tz) { e in
                    // 事件錄影從開頭播；日誌事件（連續錄影中）提早 3 秒
                    startOrSeek(e.source == .log ? e.start.addingTimeInterval(-3) : e.start, snap: false)
                }
            case .export:
                ExportSheet(device: device, channelID: channelID,
                            initialStart: controller.currentTime ?? ranges.first?.start ?? day,
                            mainStream: useMain) { withAnimation(.snappy) { showStarted = true } }
            case .library:
                NavigationStack { LibraryView { sheet = nil } }
            }
        }
        .overlay(alignment: cinema ? .top : .bottom) {
            if showStarted { startedNotice }
        }
        .onChange(of: sheet) { _, s in
            if s == .library, controller.phase == .playing { controller.togglePause() }   // 影片庫要播自己的影片
            if s == nil { UIApplication.shared.isIdleTimerDisabled = true }   // 影片庫關閉時會恢復自動鎖定
        }
        .task(id: QueryKey(channelID: channelID, day: day, conn: ObjectIdentifier(device.connection), online: device.status == .online)) {
            await loadRanges()
        }
        .task(id: QueryKey(channelID: channelID, day: day, conn: ObjectIdentifier(device.connection), online: device.status == .online)) {
            await loadEvents()
        }
        .onChange(of: scenePhase) { _, phase in
            // 切到背景：停止播放（保留目前時間），回到前景重新連線後接著播
            if phase == .background { controller.stop() }
        }
        .onChange(of: useMain) { _, _ in
            if let t = controller.currentTime { startOrSeek(t, reopen: true, snap: false) }
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
            // 摺疊／展開後畫面被重建：同一支攝影機、同一天，從原本的時間接著播
            if let nav, nav.justChangedLayout, let c = nav.playbackChannel, c.deviceID == device.id {
                channelID = c.channelID
                if let t = nav.playbackTime {
                    initialResume = t
                    day = zone.startOfDay(for: t)
                    dayZone = zone
                }
            }
        }
        .onChange(of: channelID, initial: true) { _, id in nav?.playbackChannel = CameraRef(deviceID: device.id, channelID: id) }
        // 第一次顯示、或連線後才讀到 DVR 時區：保留日曆上的日期
        .onChange(of: zone, initial: true) { _, new in
            guard new != dayZone else { return }
            day = new.sameCalendarDay(as: day, from: dayZone)
            dayZone = new
        }
        // Text(_:format:) 的時區取自環境（會蓋過格式本身的設定）：整個回放畫面以 DVR 時區顯示
        .environment(\.timeZone, tz)
        .onChange(of: controller.currentTime) { _, t in
            guard let t else { return }
            nav?.playbackTime = t
            followDay(t)
        }
        .onDisappear {
            controller.stop()
            UIApplication.shared.isIdleTimerDisabled = false
        }
    }

    // MARK: - 畫面

    /// 已加入下載的提示，幾秒後自動消失
    private var startedNotice: some View {
        HStack(spacing: 12) {
            Label("已開始下載", systemImage: "arrow.down.circle.fill")
            Button("查看影片庫") {
                showStarted = false
                sheet = .library
            }
            .fontWeight(.semibold)
        }
        .font(.subheadline)
        .fixedSize()
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(.regularMaterial, in: .capsule)
        .contentShape(.capsule)
        .padding()
        .transition(.opacity)
        .sensoryFeedback(.success, trigger: showStarted, condition: { _, on in on })
        .task {
            AccessibilityNotification.Announcement("已開始下載").post()
            try? await Task.sleep(for: .seconds(voiceOver ? 15 : 6))
            if !Task.isCancelled { withAnimation { showStarted = false } }
        }
    }

    /// 手機直放：轉成橫向滿版；分欄（iPhone Duo 展開）：留在原方向，只收起其他介面
    private func enterFullScreen() {
        showControls = true
        barVisible = true
        withAnimation(.snappy) { nav?.fullScreen = true }
        if hSize != .regular { PhoneOrientation.lockLandscape() }
    }

    private func leaveCinema() {
        if fullScreen { withAnimation(.snappy) { nav?.fullScreen = false } } else { nav?.goBack() }
    }

    private func video(badgeInset: CGFloat = 0) -> some View {
        ZStack {
            ZoomableVideo(renderer: controller.renderer, onSwipe: { switchChannel(by: $0) }, badgeInset: badgeInset)
                .id(channelID)   // 切換頻道時還原縮放
            overlay
        }
    }

    @ViewBuilder private var overlay: some View {
        if loadingRanges {
            status { ProgressView().tint(.white); Text("查詢錄影…") }
        } else if let rangeError {
            status {
                Image(systemName: "exclamationmark.triangle")
                Text(rangeError)
                Button("重試") { Task { await loadRanges() } }.buttonStyle(.bordered).tint(.white)
            }
        } else if device.status != .online && ranges.isEmpty {
            status { ProgressView().tint(.white); Text("連線中…") }
        } else if ranges.isEmpty {
            status {
                Image(systemName: "film.stack")
                Text("這天沒有錄影")
                HStack {
                    if let b = nearby.before {
                        Button { day = b } label: { Text("← \(b, format: .dateTime.month().day().inZone(tz))") }
                    }
                    if let a = nearby.after {
                        Button { day = a } label: { Text("\(a, format: .dateTime.month().day().inZone(tz)) →") }
                    }
                }
                .buttonStyle(.bordered).tint(.white)
            }
        } else {
            switch controller.phase {
            case .loading: status { ProgressView().tint(.white) }
            case .ended: status { Image(systemName: "checkmark.circle"); Text("播放結束") }
            case .failed(let e): status { Image(systemName: "exclamationmark.triangle"); Text(e) }
            default: EmptyView()
            }
        }
    }

    private func status<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        VStack(spacing: 8) { content() }
            .font(.footnote)
            .foregroundStyle(.white.opacity(0.85))
            .multilineTextAlignment(.center)
            .padding()
    }

    /// 直接列在畫面下方的事件清單（點一下跳到該時間）
    private var eventList: some View {
        List {
            Section {
                if events.isEmpty {
                    Text(loadingEvents ? "查詢事件…" : "這天沒有事件（全天連續錄影時 DVR 不會另外切出事件）")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(events) { e in
                        Button {
                            startOrSeek(e.source == .log ? e.start.addingTimeInterval(-3) : e.start, snap: false)
                        } label: {
                            EventRow(event: e, current: controller.currentTime, timeZone: tz)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } header: {
                HStack {
                    Text("事件（\(events.count)）")
                    if loadingEvents { ProgressView().controlSize(.mini) }
                }
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.top, 0, for: .scrollContent)
    }

    private var timeText: some View { timeText(.title2) }

    private func timeText(_ font: Font) -> some View {
        Group {
            if let t = controller.currentTime {
                Text(t, format: .dateTime.hour().minute().second().inZone(tz))
            } else {
                Text("--:--:--")
            }
        }
        .font(font.monospacedDigit().weight(.semibold))
    }

    private var timeline: some View {
        PhoneTimeline(day: day, timeZone: tz, ranges: ranges, current: controller.currentTime,
                      markers: events.filter { $0.source == .log }.map(\.start), zoom: $zoom) { t in
            startOrSeek(t)
        }
    }

    /// onGlass：放在玻璃控制列上時，播放鍵改用實心填色（不疊玻璃）
    private func transport(onGlass: Bool = false) -> some View {
        HStack {
            speedMenu
            Spacer()
            skipBack
            Spacer()
            playButton(onGlass: onGlass)
            Spacer()
            skipForward
            Spacer()
            audioButton
        }
        .disabled(ranges.isEmpty)
    }

    private var speedMenu: some View {
        Menu {
            Picker("速度", selection: Binding(get: { controller.speed }, set: { controller.setSpeed($0) })) {
                ForEach(speeds, id: \.self) { Text(Self.speedText($0)).tag($0) }
            }
            if advanced {
                Picker("畫質", selection: $mainStream) {
                    Text("流暢").tag(false)
                    Text("高畫質").tag(true)
                }
            }
        } label: {
            Text(Self.speedText(controller.speed))
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
        }
    }

    private var skipBack: some View {
        Button { controller.skip(-10); seekCount += 1 } label: { Image(systemName: "gobackward.10").font(.title2).frame(minWidth: 44, minHeight: 44).contentShape(.rect) }
            .accessibilityLabel("倒退 10 秒")
            .keyboardShortcut(.leftArrow, modifiers: [])   // iPad 接鍵盤：與 Mac 版相同
    }

    private var skipForward: some View {
        Button { controller.skip(10); seekCount += 1 } label: { Image(systemName: "goforward.10").font(.title2).frame(minWidth: 44, minHeight: 44).contentShape(.rect) }
            .accessibilityLabel("前進 10 秒")
            .keyboardShortcut(.rightArrow, modifiers: [])
    }

    @ViewBuilder private func playButton(onGlass: Bool = false) -> some View {
        let b = Button { togglePlay() } label: {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.title)
                .frame(width: 56, height: 56)
        }
        Group {
            if onGlass { b.buttonStyle(.borderedProminent) } else { b.buttonStyle(.glass) }
        }
        .buttonBorderShape(.circle)
        .accessibilityLabel(playing ? "暫停" : "播放")
        .keyboardShortcut(.space, modifiers: [])
    }

    private var audioButton: some View {
        Button { controller.setAudio(!controller.audioOn) } label: {
            Image(systemName: controller.audioOn ? "speaker.wave.2.fill" : "speaker.slash.fill")
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel(controller.audioOn ? "關閉聲音" : "開啟聲音")
    }

    private var dayBar: some View {
        HStack {
            Button { shiftDay(-1) } label: { Image(systemName: "chevron.left").frame(minWidth: 44, minHeight: 44) }
                .accessibilityLabel("前一天")
            Spacer()
            DatePicker("日期", selection: Binding(get: { day }, set: { day = zone.startOfDay(for: $0) }),
                       in: ...Date(), displayedComponents: .date)
                .labelsHidden()
                .environment(\.timeZone, tz)   // 以 DVR 時區選日期
            Spacer()
            Button { shiftDay(1) } label: { Image(systemName: "chevron.right").frame(minWidth: 44, minHeight: 44) }
                .disabled(isToday)
                .accessibilityLabel("後一天")
        }
    }

    /// 精簡的日期切換（直放時與時間放同一列）
    private var dayControls: some View {
        HStack(spacing: 0) {
            Button { shiftDay(-1) } label: { Image(systemName: "chevron.left").frame(minWidth: 36, minHeight: 44) }
                .accessibilityLabel("前一天")
            DatePicker("日期", selection: Binding(get: { day }, set: { day = zone.startOfDay(for: $0) }),
                       in: ...Date(), displayedComponents: .date)
                .labelsHidden()
                .environment(\.timeZone, tz)   // 以 DVR 時區選日期
            Button { shiftDay(1) } label: { Image(systemName: "chevron.right").frame(minWidth: 36, minHeight: 44) }
                .disabled(isToday)
                .accessibilityLabel("後一天")
        }
    }

    private var playing: Bool {
        switch controller.phase {
        case .playing, .loading: return true
        default: return false
        }
    }

    private static func speedText(_ s: Double) -> String { s == 0.5 ? "0.5×" : "\(Int(s))×" }

    // MARK: - 動作

    private func shiftDay(_ d: Int) {
        day = zone.day(day, adding: d)
    }

    private func loadRanges() async {
        // 播放跨日、日期自動換過去：只更新錄影範圍，影像繼續播
        if followedDay == day {
            followedDay = nil
            guard device.status == .online,
                  let r = try? await device.connection.recordRanges(channelId: channelID, day: day),
                  !Task.isCancelled else { return }
            ranges = r
            loadedDay = day
            loadedChannel = channelID
            return
        }
        let resumeAt = loadedDay == day ? controller.currentTime : (loadedDay == nil ? initialResume : nil)
        controller.stop()
        ranges = []
        rangeError = nil
        nearby = (nil, nil)
        guard device.status == .online else { return }
        loadingRanges = true
        defer { loadingRanges = false }
        do {
            let r = try await device.connection.recordRanges(channelId: channelID, day: day)
            guard !Task.isCancelled else { return }
            ranges = r
            let channelChanged = loadedChannel != nil && loadedChannel != channelID
            loadedDay = day
            loadedChannel = channelID
            if let resumeAt, !r.isEmpty {
                // 換頻道：新頻道在這個時間可能沒有錄影，沒有就跳到下一段
                startOrSeek(resumeAt, snap: channelChanged)
                return
            }
            if r.isEmpty {
                nearby = (try? await device.connection.nearestRecordingDays(channelId: channelID, around: day)) ?? (nil, nil)
                return
            }
            // 從當日第一段錄影開始（今天則從 10 分鐘前開始）；錄影段從前一天開始時從當天 00:00 播
            var start = max(r[0].start, day)
            if isToday, let last = r.last {
                start = max(start, min(last.end, Date()).addingTimeInterval(-600))
            }
            startOrSeek(start)
        } catch {
            if !Task.isCancelled { rangeError = DeviceModel.describe(error) }
        }
    }

    private func loadEvents() async {
        events = []
        guard device.status == .online else { return }
        loadingEvents = true
        defer { loadingEvents = false }
        let ev = await device.connection.events(channelIds: [channelID], day: day)
        guard !Task.isCancelled else { return }
        events = ev.sorted { $0.start < $1.start }
    }

    private func startOrSeek(_ t: Date, reopen: Bool = false, snap: Bool = true) {
        // 點到沒有錄影的空白處：跳到下一段錄影的開頭
        var target = t
        if snap, !ranges.contains(where: { $0.start <= t && t < $0.end }), let next = ranges.first(where: { $0.start > t }) {
            target = next.start
        }
        seekCount += 1
        if reopen { controller.stop() }
        controller.open(connection: device.connection, channelID: channelID, mainStream: useMain, at: target)
    }

    /// 播放時間跨過午夜（往後播到隔天，或倒退到前一天）：日期直接換過去
    private func followDay(_ t: Date) {
        guard controller.phase == .playing, loadedDay == day,
              !zone.isSameDay(t, day) else { return }
        let d = zone.startOfDay(for: t)
        followedDay = d
        day = d
    }

    private func togglePlay() {
        switch controller.phase {
        case .idle, .ended, .failed:
            if let t = controller.currentTime ?? ranges.first?.start { startOrSeek(t) }
        default:
            controller.togglePause()
        }
    }

    /// 左右滑切換：所有頻道之間循環（離線的攝影機也可能有錄影）
    private func switchChannel(by step: Int) {
        let list = device.orderedChannels.map(\.id)
        guard list.count > 1 else { return }
        let i = list.firstIndex(of: channelID) ?? 0
        channelID = list[(i + step + list.count) % list.count]
    }

    private struct AutoHide: Hashable {
        let visible, playing, scrubbing, sheet: Bool
        let action: Double
        let seek: Int
    }

    private struct QueryKey: Hashable {
        let channelID: String
        let day: Date
        let conn: ObjectIdentifier
        let online: Bool
    }
}
