import DVRKit
import SwiftUI

/// 錄影回放：一支攝影機，或最多 6 支同時回放（共用一條時間軸，操作以選取的那支為準）。直放：影像在上、時間軸與控制在下；橫放：影像全螢幕，點一下顯示／隱藏控制。
struct PlaybackView: View {
    /// 同時回放的攝影機，依格子順序；只有一支時就是 `camera`
    @State private var tiles: [CameraRef]
    /// 分割時放大選取的那一支（其他支繼續播，回到分割不用重新載入）
    @State private var enlarged = false
    /// 目前回放的攝影機，分割時是選取的那一格（左右滑影像可切換，從同一個時間接著播）。自訂畫面會換到別台 DVR，頻道 ID 可能相同，比對整個 `CameraRef`
    @State private var camera: CameraRef
    private let initialDevice: DeviceModel
    private let origin: CameraRef
    @Environment(PhoneStore.self) private var store
    private var device: DeviceModel { store.device(camera.deviceID) ?? initialDevice }
    private var channelID: String { camera.channelID }
    /// 已載入錄影範圍的攝影機（換攝影機時，接續的時間若沒有錄影就跳到下一段）
    @State private var loadedTiles: [CameraRef] = []

    /// 打開時只播這一支，要多支再按工具列的「同時回放」加入。`bookmark`：打開就跳到這個書籤的時間
    init(device: DeviceModel, channelID: String, bookmark: Bookmark? = nil) {
        initialDevice = device
        let ref = CameraRef(deviceID: device.id, channelID: channelID)
        origin = ref
        _tiles = State(initialValue: [ref])
        _camera = State(initialValue: ref)
        if let bookmark {
            _pendingBookmark = State(initialValue: bookmark)
            _day = State(initialValue: device.timeZone.startOfDay(for: bookmark.time))
            _dayZone = State(initialValue: device.timeZone)
        }
    }

    @State private var controller = MultiPlaybackController()
    @State private var day = DVRTimeZone.device.today
    /// `day` 是以哪個時區算出的（換成 DVR 時區時保留日曆上的日期）
    @State private var dayZone = DVRTimeZone.device
    /// 時間軸上的錄影範圍（分割時是所有格子合起來的）
    @State private var ranges: [DVRConnection.RecordRange] = []
    /// 每支攝影機自己的錄影範圍
    @State private var rangesOf: [CameraRef: [DVRConnection.RecordRange]] = [:]
    @State private var loadingRanges = false
    @State private var rangeError: String?
    @State private var nearby: (before: Date?, after: Date?) = (nil, nil)
    @State private var zoom: Double = 6   // 預設顯示 4 小時
    @State private var events: [DVRConnection.RecordEvent] = []
    @State private var loadingEvents = false
    @State private var sheet: SheetKind?
    @State private var showStarted = false
    @State private var bookmarkNotice: BookmarkNotice?
    /// iPad、iPhone Duo 展開：書籤面板
    @State private var showBookmarks = false
    /// 正在輸入備註的書籤
    @State private var editingNote: Bookmark?
    /// 點了書籤、等那一天的錄影範圍載入後要跳過去
    @State private var pendingBookmark: Bookmark?
    /// 選的時間在別天：等那一天的錄影範圍載入後再跳過去
    @State private var pendingTime: Date?
    /// 按時間打開的滾輪
    @State private var showTime = false
    /// 加一就重新載入錄影範圍（攝影機、日期都沒變時）
    @State private var reload = 0
    /// 標示的下載段落（起點、終點）；有起點就是標示中
    @State private var markIn: Date?
    @State private var markOut: Date?
    /// 摺疊／展開後還原的日期：不是使用者換日期，不清除標示
    @State private var restoredDay: Date?
    /// 已開始下載標示的段落：視窗關閉後清除標示
    @State private var clearMarksOnDismiss = false
    /// 用說的選時段時先暫停並關掉聲音（免得錄影的聲音被收進去），視窗關閉後還原
    @State private var voiceResume: (play: Bool, audio: Bool)?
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
    @Environment(\.showDownloads) private var showDownloads
    @State private var awake = UUID()
    /// 橫向滿版：影像底部的時間軸列（播放中會自動收起）
    @State private var barVisible = true
    @State private var scrubbing = false
    /// 影像兩側有黑邊放按鈕（按鈕不擋畫面，時間軸收起時可以留著）
    @State private var sideSpaceForButtons = true
    /// 全畫面的月曆（從日期按鈕彈出）；開著時控制列不收起，否則月曆會跟著按鈕消失
    @State private var showCalendar = false
    /// 每次跳轉加一，讓自動收起重新計時
    @State private var seekCount = 0
    /// 摺疊／展開換版面後，第一次載入要接著播的時間
    @State private var initialResume: Date?
    /// 重建前是暫停的：接著播的時候停在那一格
    @State private var resumePaused = false
    /// 播放跨過午夜、日期自動換過去時設定：重新載入當天錄影範圍但不中斷播放
    @State private var followedDay: Date?

    /// 影像全螢幕的版面：手機橫放，或按了「全畫面」
    private var landscape: Bool { vSize == .compact || fullScreen }
    private var fullScreen: Bool { nav?.fullScreen ?? false }
    /// 全畫面且寬高都充裕（iPhone Duo 展開內螢幕、iPad）
    private var roomyFullScreen: Bool { fullScreen && hSize == .regular && vSize != .compact }
    /// 控制列上的時間：iPhone Duo 外螢幕較窄（兩側沒有黑邊），不顯示，寬度留給時間軸
    private var showsBarTime: Bool { sideSpaceForButtons || roomyFullScreen }
    private var sideInset: CGFloat { hSize == .regular ? 16 : 0 }
    /// 自訂畫面混放多台 DVR 時，標出是哪一台
    private var dvrName: String? {
        Set((multi ? tiles : store.siblings(of: camera, nav: nav)).map(\.deviceID)).count > 1 ? device.config.name : nil
    }
    private var cinemaTitle: String {
        (dvrName.map { "\($0)・" } ?? "") + "\(device.displayName(channelID))・\(day.formatted(.dateTime.month().day().weekday().inZone(tz)))"
    }

    /// 畫面大小（判斷寬螢幕，例如 iPhone Duo 展開）
    @State private var size: CGSize = .zero
    /// 寬螢幕但不是一般手機橫放：影像放最大，控制項併成兩列
    private var wide: Bool { !landscape && size.width > size.height * 1.15 }
    /// 直放時影像與控制項之外還剩約 110 pt 以上（約 2 筆事件）（例如 iPhone Duo 外螢幕），事件清單直接列在下方
    private var inlineEvents: Bool {
        !landscape && !wide && size.height - (split ? splitHeight : (size.width - sideInset * 2) * 9 / 16) - 230 > 110
    }
    private var multi: Bool { tiles.count > 1 }
    /// 正在顯示分割畫面
    private var split: Bool { multi && !enlarged }
    /// 直放時分割畫面能用的大小：要留給時間軸與控制列
    private var splitArea: CGSize {
        CGSize(width: size.width - max(sideInset, SplitPlayback.spacing) * 2, height: max(size.height - 240, 120))
    }
    private var splitHeight: CGFloat {
        SplitPlayback.height(rows: SplitPlayback.portraitRows(tiles.count, in: splitArea), in: splitArea)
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
        case events, export, bookmarks, cameras
        var id: String { rawValue }
    }

    var body: some View {
        Group {
            if landscape {
                CinemaLayout(showButtons: showControls || voiceOver, showBar: barVisible || voiceOver,
                             barExtra: marking ? 52 : 0,
                             title: cinemaTitle, sideSpace: $sideSpaceForButtons) {
                    let show = !barVisible
                    withAnimation(.snappy) { showControls = show; barVisible = show }
                } video: { video(badgeInset: $0) } leadingTop: {
                    Button { leaveCinema() } label: {
                        CinemaButtonLabel(title: fullScreen ? "結束全畫面" : "返回",
                                          systemImage: fullScreen ? "arrow.down.right.and.arrow.up.left" : "chevron.left")
                    }
                    .keyboardShortcut(.cancelAction)   // 接鍵盤時按 Esc
                } leadingBottom: {
                    camerasButton.foregroundStyle(.white).cinemaButton()
                    speedMenu.foregroundStyle(.white).cinemaButton()
                } trailingTop: {
                    Button { sheet = .events } label: { CinemaButtonLabel(title: "事件", systemImage: "list.bullet.rectangle") }
                    Button { sheet = .export } label: { CinemaButtonLabel(title: "下載", systemImage: "square.and.arrow.down") }
                        .disabled(cameraRanges.isEmpty)
                } trailingBottom: {
                    bookmarkButton.foregroundStyle(.white).cinemaButton()
                    Button { controller.setAudio(!controller.audioOn) } label: {
                        CinemaButtonLabel(title: controller.audioOn ? "關閉聲音" : "開啟聲音",
                                          systemImage: controller.audioOn ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    }
                } bar: {
                    VStack(spacing: 8) {   // 時間軸的時刻數字會往上超出 8 pt
                        if marking { markBar.disabled(ranges.isEmpty) }
                        HStack(spacing: 2) {
                            Group {
                                skipBack
                                Button { togglePlay() } label: {
                                    Image(systemName: playing ? "pause.fill" : "play.fill").font(.title2).frame(width: 48, height: 44).contentShape(.rect)
                                }
                                .accessibilityLabel(playing ? "暫停" : "播放")
                                .keyboardShortcut(.space, modifiers: [])
                                skipForward
                                PhoneTimeline(day: day, timeZone: tz, ranges: shownRanges, current: controller.currentTime,
                                              markers: events.filter { $0.source == .log }.map(\.start),
                                              bookmarks: store.bookmarks.times(of: camera),
                                              markIn: markIn, markOut: markOut, zoom: $zoom, compact: true,
                                              onInteracting: { scrubbing = $0 }) { startOrSeek($0) }
                                    .padding(.horizontal, 6)
                            }
                            .disabled(ranges.isEmpty)
                            cinemaDayButton   // 沒有錄影的日期也要能按，才換得回去
                            if showsBarTime {
                                timeButton(timeText(.footnote).lineLimit(1).fixedSize().frame(minHeight: 44),
                                           arrowEdge: vSize == .compact ? .trailing : .bottom)
                            }
                            markButton(idle: .primary)
                        }
                    }
                }
                .buttonStyle(.plain)
                // 播放中 4 秒沒有操作：收起蓋在影像上的時間軸（兩側按鈕不擋畫面，留著）
                .task(id: AutoHide(visible: barVisible, playing: controller.phase == .playing, scrubbing: scrubbing,
                                   sheet: sheet != nil || showCalendar || showBookmarks || editingNote != nil || showTime, marking: marking, action: controller.speed, seek: seekCount)) {
                    guard barVisible, controller.phase == .playing, !scrubbing, !marking, sheet == nil, !showCalendar, !showBookmarks, editingNote == nil, !showTime, !voiceOver else { return }
                    try? await Task.sleep(for: .seconds(4))
                    guard !Task.isCancelled else { return }
                    withAnimation(.snappy) {
                        barVisible = false
                        if !sideSpaceForButtons { showControls = false }
                    }
                }
            } else if wide {
                VStack(spacing: 8) {
                    framedVideo(cornerRadius: 12)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    timeline
                    if marking { markBar.frame(maxWidth: 600) }
                    // 放不下時改用精簡的日期，再不行就分兩列（例如 iPhone Duo 展開又開著側邊欄）
                    ViewThatFits(in: .horizontal) {
                        wideControls { dayBar }
                        wideControls { dayControls }
                        VStack(spacing: 4) {
                            transport
                            dayAndTime
                        }
                    }
                    zoneNotice
                }
                .padding(.horizontal)
                .padding(.bottom, 4)
            } else {
                VStack(spacing: 8) {
                    framedVideo(cornerRadius: hSize == .regular ? 12 : 0)
                        .frame(height: split ? splitHeight : nil)
                        .padding(.horizontal, split ? max(sideInset, SplitPlayback.spacing) : sideInset)   // 手機直放：影像貼齊左右邊緣
                        .layoutPriority(1)   // 下方清單不可擠壓影像
                    timeline.padding(.horizontal)
                    if marking { markBar.padding(.horizontal) }
                    transport.padding(.horizontal)
                    dayAndTime.padding(.horizontal)
                    zoneNotice.padding(.horizontal)
                    if inlineEvents {
                        eventList
                    } else {
                        Spacer()
                    }
                }
            }
        }
        .ignoresSafeArea(.keyboard)   // 輸入書籤備註時，後面的影像不要縮小重排
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .onChange(of: bookmarkPanel) { showBookmarks = false }
        .onChange(of: roomyFullScreen) { showControls = true; barVisible = true }   // 全畫面時摺疊／展開：讓使用者看到按鈕在哪
        .navigationTitle(split ? "" : device.displayName(channelID))   // 分割時名稱在格子上，標題列也放不下
        .navigationSubtitle(split ? "" : dvrName ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            // 滿版影像時連按鈕本身都拿掉，不能只隱藏導覽列：iPhone Duo 展開再摺疊後，
            // 轉向時系統的直排按鈕欄可能沒收起來，按鈕會一直留在影像上
            if !landscape {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { enterFullScreen() } label: {
                        Label("全畫面", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    camerasButton
                    if !inlineEvents {
                        Button { sheet = .events } label: { Label("事件", systemImage: "list.bullet.rectangle") }
                    }
                    Button { sheet = .export } label: { Label("下載", systemImage: "square.and.arrow.down") }
                        .disabled(cameraRanges.isEmpty)
                }
            }
        }
        .sheet(item: $sheet, onDismiss: {
            if clearMarksOnDismiss { clearMarksOnDismiss = false; withAnimation(.snappy) { clearMarks() } }
            endVoice()
        }) { kind in
            switch kind {
            case .events:
                EventsSheet(events: events, loading: loadingEvents, current: controller.currentTime, timeZone: tz) { e in
                    // 事件錄影從開頭播；日誌事件（連續錄影中）提早 3 秒
                    startOrSeek(e.source == .log ? e.start.addingTimeInterval(-3) : e.start, snap: false)
                }
            case .export:
                ExportSheet(device: device, channelID: channelID,
                            initialStart: controller.currentTime ?? cameraRanges.first?.start ?? day,
                            marked: markedRange, mainStream: useMain,
                            // 取整秒：不然「剛剛那三十秒」會標成 31 秒
                            voiceNow: controller.currentTime.map { Date(timeIntervalSince1970: $0.timeIntervalSince1970.rounded(.down)) },
                            hasRecording: hasRecording,
                            onVoice: { $0 ? beginVoice() : endVoice() },
                            onPick: { m in
                    showControls = true
                    barVisible = true
                    withAnimation(.snappy) { markIn = m.start; markOut = m.end }
                    startOrSeek(m.start)   // 跳到起點：先關掉下載畫面也能確認是不是這一段
                }) {
                    withAnimation(.snappy) { showStarted = true }
                    clearMarksOnDismiss = true
                }
            case .cameras:
                PlaybackCamerasSheet(cameras: tiles) { setTiles($0) }.equatable()
            case .bookmarks:
                BookmarksSheet(ref: camera) { pickBookmark($0) }.equatable()
            }
        }
        .overlay(alignment: landscape ? .top : .bottom) {   // 全畫面時控制列在下方，提示放上面
            if let bookmarkNotice { notice(bookmarkNotice) } else if showStarted { startedNotice }
        }
        .bookmarkNoteEditor($editingNote)
        .background {   // iPad 接鍵盤：與 Mac 版相同
            Button("加入書籤") { addBookmark() }
                .keyboardShortcut("b", modifiers: [])
                .opacity(0)
                .accessibilityHidden(true)
        }
        .task(id: RangesKey(tiles: tiles, day: day, reload: reload, devices: tiles.map { ref in
            store.device(ref.deviceID).map { .init(conn: ObjectIdentifier($0.connection), online: $0.status == .online) }
        })) {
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
            ScreenAwake.set(awake, true)
            // 摺疊／展開後畫面被重建：同一支攝影機、同一天，從原本的時間接著播
            if let nav, nav.justChangedLayout, let c = nav.playbackChannel, nav.followsPlayback(c, from: camera) {
                camera = c
                let saved = nav.playbackTiles
                tiles = saved.cameras.contains(c) ? saved.cameras : [c]
                enlarged = saved.enlarged
                pendingBookmark = nil
                if let t = nav.playbackTime {
                    initialResume = t
                    let d = zone.startOfDay(for: t)
                    if d != day { restoredDay = d }
                    day = d
                    dayZone = zone
                    (markIn, markOut) = nav.playbackMarks
                    let c = nav.playbackControls
                    zoom = c.zoom
                    controller.setSpeed(c.speed)
                    controller.setAudio(c.audio)
                    resumePaused = c.paused
                }
            }
        }
        .onChange(of: camera, initial: true) { _, c in
            nav?.playbackChannel = c
            if multi, c.deviceID != origin.deviceID { nav?.playbackJumpOrigin = origin }
        }
        .onChange(of: tiles, initial: true) { _, t in nav?.playbackTiles = (t, enlarged) }
        .onChange(of: enlarged) { _, on in nav?.playbackTiles = (tiles, on) }
        // 第一次顯示、或連線後才讀到 DVR 時區：保留日曆上的日期
        .onChange(of: zone, initial: true) { _, new in
            guard new != dayZone else { return }
            // 連線後才讀到 DVR 時區，而書籤還沒跳過去：以書籤的時間重新算是哪一天
            if let b = pendingBookmark, b.camera == camera {
                day = new.startOfDay(for: b.time)
                dayZone = new
                return
            }
            // 分割時選到另一台 DVR 的格子，日期的起點一樣：繼續播
            if multi, let t = controller.currentTime, new.startOfDay(for: t) == day {
                dayZone = new
                return
            }
            // 自訂畫面換到時區不同的 DVR：以播放中的時間為準，接著播同一個時間點
            if loadedDay != nil, let t = controller.currentTime {
                let d = new.startOfDay(for: t)
                if d != day { restoredDay = d }
                day = d
                dayZone = new
                initialResume = t
                loadedDay = nil
                return
            }
            day = new.sameCalendarDay(as: day, from: dayZone)
            dayZone = new
        }
        // Text(_:format:) 的時區取自環境（會蓋過格式本身的設定）：整個回放畫面以 DVR 時區顯示
        .environment(\.timeZone, tz)
        // 使用者換日期時清除標示；播放跨過午夜不清，段落可以跨日
        .onChange(of: day) { _, d in
            if followedDay != d, restoredDay != d { clearMarks() }
            restoredDay = nil
        }
        .onChange(of: [markIn, markOut]) { _, m in nav?.playbackMarks = (m[0], m[1]) }
        .onChange(of: controller.speed, initial: true) { _, v in nav?.playbackControls.speed = v }
        .onChange(of: controller.audioOn, initial: true) { _, on in nav?.playbackControls.audio = on }
        .onChange(of: zoom, initial: true) { _, z in nav?.playbackControls.zoom = z }
        .onChange(of: controller.phase) { _, p in
            // 停止、載入中不算：重建前的那次停止不能蓋掉
            if p == .paused { nav?.playbackControls.paused = true } else if p == .playing { nav?.playbackControls.paused = false }
        }
        .onChange(of: controller.currentTime) { _, t in
            guard let t else { return }
            nav?.playbackTime = t
            followDay(t)
        }
        .onDisappear {
            controller.stop()
            ScreenAwake.set(awake, false)
        }
    }

    // MARK: - 畫面

    /// 已加入下載的提示，幾秒後自動消失
    private var startedNotice: some View {
        HStack(spacing: 12) {
            Label("已開始下載", systemImage: "arrow.down.circle.fill")
            Button("查看下載項目") {
                showStarted = false
                nav?.fullScreen = false   // 手機全畫面時轉回直向
                showDownloads()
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

    private struct BookmarkNotice: Equatable {
        let id = UUID()
        let text: String
        var bookmark: Bookmark?
    }

    /// 加入書籤（可接著加備註）、書籤的錄影已不在時的提示
    private func notice(_ n: BookmarkNotice) -> some View {
        HStack(spacing: 12) {
            Label(n.text, systemImage: n.bookmark == nil ? "exclamationmark.circle" : "bookmark.fill")
            if let b = n.bookmark {
                Button("加備註") { bookmarkNotice = nil; editingNote = b }.fontWeight(.semibold)
            }
        }
        .font(.subheadline)
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(.regularMaterial, in: .capsule)
        .contentShape(.capsule)
        .padding()
        .transition(.opacity)
        .sensoryFeedback(.success, trigger: n.id) { _, _ in n.bookmark != nil }
        .task(id: n.id) {
            AccessibilityNotification.Announcement(n.text).post()
            try? await Task.sleep(for: .seconds(voiceOver ? 15 : 5))
            if !Task.isCancelled { withAnimation { bookmarkNotice = nil } }
        }
    }

    /// 手機直放：轉成橫向滿版；分欄（iPhone Duo 展開）：留在原方向，只收起其他介面
    private func enterFullScreen() {
        showControls = true
        barVisible = true
        withAnimation(.snappy) { nav?.fullScreen = true }
        PhoneOrientation.lockLandscape()   // iPad 與展開的 Duo 不會真的鎖
    }

    private func leaveCinema() {
        if fullScreen { withAnimation(.snappy) { nav?.fullScreen = false } } else { nav?.goBack() }
    }

    private func video(badgeInset: CGFloat = 0) -> some View {
        ZStack {
            if split {
                SplitPlayback(tiles: tiles.map { SplitTile(ref: $0, name: tileName($0), gap: gap(of: $0)) },
                              subs: controller.subs, selected: camera,
                              rows: { landscape || wide ? AutoGrid.rows(count: tiles.count, in: $0, spacing: SplitPlayback.spacing)
                                  : SplitPlayback.portraitRows(tiles.count, in: splitArea) },
                              onTap: { tapTile($0) }, onEnlarge: { select($0); enlarged = true },
                              onRemove: { ref in setTiles(tiles.filter { $0 != ref }) })
                    // 兩側有黑邊放按鈕時，格子不要排到按鈕下面
                    .padding(.horizontal, landscape && sideSpaceForButtons ? badgeInset : 0)
            } else {
                ZoomableVideo(renderer: controller.renderer, onSwipe: { switchChannel(by: $0) }, badgeInset: badgeInset,
                              onBack: multi ? { enlarged = false } : nil)
                    .id(camera)   // 切換頻道時還原縮放
            }
            // 換到沒有錄影的日期：蓋掉前一天留下的畫面，免得誤會是那天的影像（左右滑換攝影機仍可用）
            if noRecording { Color.black.allowsHitTesting(false) }
            overlay
        }
    }

    /// 直放與寬螢幕：單一影像固定 16:9，分割時用滿給它的空間
    @ViewBuilder private func framedVideo(cornerRadius: CGFloat) -> some View {
        if split {
            video()
        } else {
            video().aspectRatio(16 / 9, contentMode: .fit).background(.black).clipShape(.rect(cornerRadius: cornerRadius))
        }
    }

    /// 格子上的名稱；混放多台 DVR 時加上是哪一台
    private func tileName(_ ref: CameraRef) -> String {
        guard let d = store.device(ref.deviceID) else { return "攝影機" }
        return (dvrName == nil ? "" : "\(d.config.name)・") + d.displayName(ref.channelID)
    }

    /// 這支攝影機現在為什麼沒有影像；有錄影（或還不知道）時為 nil
    private func gap(of ref: CameraRef) -> PlaybackGap? {
        guard store.device(ref.deviceID)?.status == .online else { return .offline }
        guard let list = rangesOf[ref] else { return nil }
        guard let last = list.map(\.end).max() else { return .noRecording }
        guard let t = controller.currentTime else { return nil }
        // 今天的清單是打開時查的，之後才錄到的不算沒有
        if isToday, t >= last { return nil }
        // 前後差幾秒是兩段錄影之間的小空隙
        return list.contains { $0.start.addingTimeInterval(-5) <= t && t < $0.end.addingTimeInterval(5) } ? nil : .noRecording
    }

    /// 選取的那支自己的錄影範圍（下載、語音選時段用）
    private var cameraRanges: [DVRConnection.RecordRange] { multi ? rangesOf[camera] ?? [] : ranges }
    /// 時間軸上畫的：分割時是所有格子合起來的，放大一支時只有那一支
    private var shownRanges: [DVRConnection.RecordRange] { enlarged ? cameraRanges : ranges }

    private var noRecording: Bool { !loadingRanges && rangeError == nil && anyOnline && ranges.isEmpty }
    private var anyOnline: Bool { tiles.contains { store.device($0.deviceID)?.status == .online } }

    @ViewBuilder private var overlay: some View {
        if loadingRanges {
            status { ProgressView().tint(.white); Text("查詢錄影…") }
        } else if let rangeError {
            status {
                Image(systemName: "exclamationmark.triangle")
                Text(rangeError)
                Button("重試") { Task { await loadRanges() } }.buttonStyle(.bordered).tint(.white)
            }
        } else if !anyOnline && ranges.isEmpty {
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
        } else if multi {
            // 分割時每一格自己顯示狀態
            if enlarged, let i = tiles.firstIndex(of: camera) { PlaybackTileStatus(gap: gap(of: camera), phase: controller.subs[i].phase) }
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

    private func timeText(_ font: Font, weight: Font.Weight = .semibold) -> some View {
        Group {
            if let t = controller.currentTime {
                Text(t, format: .dateTime.hour().minute().second().inZone(tz))
            } else {
                Text("--:--:--")
            }
        }
        .font(font.monospacedDigit().weight(weight))
    }

    private var timeline: some View {
        PhoneTimeline(day: day, timeZone: tz, ranges: shownRanges, current: controller.currentTime,
                      markers: events.filter { $0.source == .log }.map(\.start),
                      bookmarks: store.bookmarks.times(of: camera),
                      markIn: markIn, markOut: markOut, zoom: $zoom) { t in
            startOrSeek(t)
        }
    }

    private var transport: some View {
        // 書籤放在這裡：導覽列再多一個按鈕，標題會被擠掉。左右同寬，播放鍵才會在正中間
        HStack(spacing: 0) {
            HStack(spacing: 0) {
                speedMenu.disabled(ranges.isEmpty)
                bookmarkButton
            }
            .frame(width: 92, alignment: .leading)
            Group {
                Spacer(minLength: 0)
                skipBack
                Spacer(minLength: 0)
                playButton
                Spacer(minLength: 0)
                skipForward
                Spacer(minLength: 0)
            }
            .disabled(ranges.isEmpty)
            HStack(spacing: 0) {
                markButton(idle: .tint)
                audioButton.disabled(ranges.isEmpty)
            }
            .frame(width: 92, alignment: .trailing)
        }
    }

    private var speedMenu: some View {
        SpeedMenu(speed: controller.speed, mainStream: advanced ? mainStream : nil,
                  onSpeed: { controller.setSpeed($0) }, onStream: { mainStream = $0 }).equatable()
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

    private var playButton: some View {
        Button { togglePlay() } label: {
            Image(systemName: playing ? "pause.fill" : "play.fill")
                .font(.title)
                .frame(width: 56, height: 56)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .accessibilityLabel(playing ? "暫停" : "播放")
        .keyboardShortcut(.space, modifiers: [])
    }

    /// 選擇要同時回放哪幾支攝影機
    private var camerasButton: some View {
        Button { sheet = .cameras } label: {
            Label("同時回放", systemImage: multi ? "square.grid.2x2.fill" : "square.grid.2x2")
                .labelStyle(.iconOnly)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .accessibilityLabel("同時回放其他攝影機")
        .accessibilityValue(multi ? "\(tiles.count) 支" : "")
    }

    private var audioButton: some View {
        Button { controller.setAudio(!controller.audioOn) } label: {
            Image(systemName: controller.audioOn ? "speaker.wave.2.fill" : "speaker.slash.fill")
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel(controller.audioOn ? "關閉聲音" : "開啟聲音")
    }

    /// 寬螢幕的控制列：日期、播放、時間與其他按鈕排成一列
    private func wideControls(@ViewBuilder day: () -> some View) -> some View {
        HStack(spacing: 8) {
            day().frame(maxWidth: 300, alignment: .leading)
            Spacer(minLength: 0)
            Group {
                skipBack
                playButton
                skipForward
            }
            .disabled(ranges.isEmpty)
            Spacer(minLength: 0)
            HStack(spacing: 4) {
                boxedTime
                bookmarkButton
                markButton(idle: .tint)
                Group {
                    speedMenu
                    audioButton
                }
                .disabled(ranges.isEmpty)
            }
            .frame(maxWidth: 300, alignment: .trailing)
        }
    }

    private var dayAndTime: some View {
        HStack(spacing: 0) {
            dayControls
            Spacer()
            boxedTime
        }
    }

    private var dayBar: some View {
        HStack {
            Button { shiftDay(-1) } label: { Image(systemName: "chevron.left").frame(minWidth: 44, minHeight: 44) }
                .accessibilityLabel("前一天")
            Spacer()
            dayButton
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
            dayButton
            Button { shiftDay(1) } label: { Image(systemName: "chevron.right").frame(minWidth: 36, minHeight: 44) }
                .disabled(isToday)
                .accessibilityLabel("後一天")
        }
    }

    /// 目前的日期，按下去彈出月曆
    private var dayButton: some View {
        Button { showCalendar = true } label: {
            Text(day, format: .dateTime.year().month(.defaultDigits).day().inZone(tz)).monospacedDigit().fixedSize()
        }
        .buttonStyle(.bordered)
        .tint(.primary)
        .accessibilityLabel("選擇日期")
        .accessibilityValue(day.formatted(.dateTime.month().day().weekday().inZone(tz)))
        .popover(isPresented: $showCalendar, arrowEdge: .bottom) { dayCalendar }
    }

    private var dayCalendar: some View {
        DayCalendar(day: day, latest: zone.today, timeZone: tz, start: wheelStart, short: vSize == .compact,
                    onPick: { showCalendar = false; day = zone.startOfDay(for: $0) },
                    onGo: { showCalendar = false; jump(to: $0) })
            .equatable()
            .presentationCompactAdaptation(.popover)   // 手機也用彈出框，影像仍看得到
    }

    /// 滾輪一開始停在目前播放的時間；沒有在播就停在現在幾點
    private var wheelStart: Date { controller.currentTime ?? Date() }

    /// 控制列上的時間：字級、粗細、高度都和左邊的日期按鈕一樣
    private var boxedTime: some View {
        timeButton(timeText(.body, weight: .regular).lineLimit(1).fixedSize())
            .buttonStyle(.bordered)
            .tint(.primary)
    }

    /// 目前播放的時間，按下去用滾輪選時、分、秒
    private func timeButton(_ text: some View, arrowEdge: Edge = .bottom) -> some View {
        Button { showTime = true } label: { text.contentShape(.rect) }
            .accessibilityHint("選擇要播放的時間")
            .popover(isPresented: $showTime, arrowEdge: arrowEdge) {
                TimeWheels(day: day, start: wheelStart, timeZone: tz) { showTime = false; jump(to: $0) }
                    .equatable()
                    .presentationCompactAdaptation(.popover)
            }
    }

    /// 全畫面時間軸旁的日期按鈕：圖示就是目前的日期，按下去彈出月曆，選了就換日
    private var cinemaDayButton: some View {
        Button { showCalendar = true } label: {
            Label("選擇日期", systemImage: "\(calendar.component(.day, from: day)).calendar")
                .labelStyle(.iconOnly)
                .font(.title2)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .accessibilityValue(day.formatted(.dateTime.month().day().weekday().inZone(tz)))
        // 手機橫放時按鈕上方的高度放不下月曆：往左邊彈出，才能用滿整個高度
        .popover(isPresented: $showCalendar, arrowEdge: vSize == .compact ? .trailing : .bottom) { dayCalendar }
    }

    /// DVR 時區的日曆
    private var calendar: Calendar {
        var c = Calendar.current
        c.timeZone = tz
        return c
    }

    private var playing: Bool {
        switch controller.phase {
        case .playing, .loading: return true
        default: return false
        }
    }

    // MARK: - 動作

    private var marking: Bool { markIn != nil }

    private var markedRange: ClosedRange<Date>? {
        guard let markIn, let markOut else { return nil }
        return markIn...markOut
    }

    /// 開始標示：起點先設在目前位置；標示中再按一次取消
    /// `idle`：沒有在標示時的顏色，和旁邊的按鈕一致
    private func markButton(idle: some ShapeStyle) -> some View {
        let disabled = ranges.isEmpty || controller.currentTime == nil
        return Button {
            withAnimation(.snappy) { if marking { clearMarks() } else { setMark(start: true) } }
        } label: {
            Label(marking ? "清除標示" : "標示段落", systemImage: "timeline.selection")
                .labelStyle(.iconOnly)
                .foregroundStyle(marking ? AnyShapeStyle(TimelineStyle.markColor) : disabled ? AnyShapeStyle(.tertiary) : AnyShapeStyle(idle))
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(.rect)
        }
        .disabled(disabled)
    }

    /// 寬高都充裕（iPad、iPhone Duo 展開）：和 Mac 版一樣彈出面板；其他是小選單
    private var bookmarkPanel: Bool { hSize == .regular && vSize != .compact }

    @ViewBuilder private var bookmarkButton: some View {
        if bookmarkPanel {
            Button { showBookmarks.toggle() } label: { BookmarkMenu.label }
                .popover(isPresented: $showBookmarks) {
                    // iPhone Duo 展開時按鈕上方約 460 pt，面板太高會被切掉
                    BookmarksSheet(ref: camera, panel: true, panelHeight: size.height < 700 ? 410 : 500,
                                   canAdd: bookmarkTime != nil, onAdd: { addBookmark() }) { pickBookmark($0) }
                        .equatable()
                        .environment(store)
                        .preferredColorScheme(landscape ? .dark : nil)   // 滿版影像的控制項是深色，面板會沿用白字
                }
        } else {
            BookmarkMenu(canAdd: bookmarkTime != nil, onAdd: { addBookmark() }, onList: { sheet = .bookmarks }).equatable()
        }
    }

    /// 可以加書籤的播放時間（換到別的日期、還沒開始播放時沒有）
    private var bookmarkTime: Date? {
        guard !ranges.isEmpty, let t = controller.currentTime, zone.isSameDay(t, day), !multi || gap(of: camera) == nil else { return nil }
        return t
    }

    /// 在目前播放的時間加入書籤
    private func addBookmark() {
        guard let t = bookmarkTime else { return }
        let r = store.bookmarks.add(camera, at: t)
        withAnimation { bookmarkNotice = BookmarkNotice(text: store.message(r), bookmark: r.bookmark) }
    }

    /// 點書籤：換到那支攝影機、那一天，再跳到書籤的時間
    private func pickBookmark(_ b: Bookmark) {
        guard let z = store.device(b.camera.deviceID)?.timeZone else { return }
        let d = z.startOfDay(for: b.time)
        // 已載入的範圍裡沒有：可能是打開之後才錄的，重新載入再判斷
        if tiles.contains(b.camera), d == day, loadedDay == day, !loadingRanges, b.isCovered(by: rangesOf[b.camera] ?? []) {
            select(b.camera)
            startOrSeek(b.time, snap: false)
            return
        }
        if b.camera.deviceID != origin.deviceID { nav?.playbackJumpOrigin = origin }
        followedDay = nil
        pendingBookmark = b
        pendingTime = nil
        if !tiles.contains(b.camera), let i = tiles.firstIndex(of: camera) { tiles[i] = b.camera }   // 換掉選取的那一格
        select(b.camera)
        dayZone = z
        day = d
        reload += 1
    }

    /// 選好的時間：換到那一天，再跳到那一秒
    private func jump(to t: Date) {
        let d = zone.startOfDay(for: t)
        // 今天的錄影清單是打開時查的：找不到就重新查一次，可能是之後才錄的
        if d == day, loadedDay == day, loadedTiles == tiles, !loadingRanges, !isToday || ranges.playable(near: t)?.exact == true {
            playNearest(t)
            return
        }
        followedDay = nil
        pendingBookmark = nil
        pendingTime = t
        day = d
        reload += 1
    }

    /// 那個時間沒有錄影就播最接近的一段，並說明實際從幾點開始
    private func playNearest(_ t: Date) {
        guard let p = ranges.playable(near: t) else { return }   // 這一天完全沒有錄影：畫面上已經有說明
        if !p.exact {
            withAnimation { bookmarkNotice = BookmarkNotice(text: "這個時間沒有錄影，改從 \(p.time.formatted(.dateTime.hour().minute().second().inZone(tz))) 播放") }
        }
        startOrSeek(p.time, snap: false)
    }

    private func beginVoice() {
        voiceResume = (playing, controller.audioOn)
        if playing { controller.togglePause() }
        controller.setAudio(false)
    }

    private func endVoice() {
        guard let r = voiceResume else { return }
        voiceResume = nil
        if r.audio { controller.setAudio(true) }
        if r.play { controller.togglePause() }   // 視窗開著時只有 beginVoice 會暫停
    }

    /// 這段時間有沒有錄影。今天的清單是打開時查的，之後才錄到的不算沒有
    private func hasRecording(_ m: SpokenRange.Match) -> Bool {
        let end = m.end ?? m.start.addingTimeInterval(1)
        return cameraRanges.contains { $0.start < end && m.start < $0.end } || (isToday && cameraRanges.last.map { end > $0.end } ?? false)
    }

    private var markBar: some View {
        MarkBar(markIn: markIn, markOut: markOut, timeZone: tz,
                onIn: { setMark(start: true) }, onOut: { setMark(start: false) },
                onJump: { startOrSeek($0, snap: false) },
                onDownload: { sheet = .export },
                onClose: { withAnimation(.snappy) { clearMarks() } })
            .transition(.opacity)
    }

    /// 把起點或終點設在目前播放的位置。DVR 以秒為單位：起點往前、終點往後對齊整秒，顯示的長度與下載的一致
    private func setMark(start: Bool) {
        guard let t = controller.currentTime?.timeIntervalSince1970 else { return }
        if start { markIn = Date(timeIntervalSince1970: t.rounded(.down)) } else { markOut = Date(timeIntervalSince1970: t.rounded(.up)) }
        guard let a = markIn, let b = markOut else { return }
        if b < a { markIn = b; markOut = a }   // 終點在起點之前：對調
        if a == b { markOut = a.addingTimeInterval(1) }
    }

    private func clearMarks() { markIn = nil; markOut = nil }

    private func shiftDay(_ d: Int) {
        day = zone.day(day, adding: d)
    }

    private func loadRanges() async {
        let refs = tiles
        let jumping = pendingBookmark != nil || pendingTime != nil
        // 播放跨日、日期自動換過去：只更新錄影範圍，影像繼續播
        let followed = followedDay == day && !jumping
        if followed { followedDay = nil }
        let sameDay = loadedDay == day
        // 同一天裡加入或移除幾支：其他支繼續播
        let keep = followed || (sameDay && !jumping && controller.isActive && !Set(refs).isDisjoint(with: loadedTiles))
        let current = controller.currentTime
        let online = refs.filter { store.device($0.deviceID)?.status == .online }
        if followed, online.isEmpty { return }
        if !keep || online.isEmpty {
            controller.stop()
            ranges = []
            rangesOf = [:]
            nearby = (nil, nil)
        }
        rangeError = nil
        loadingRanges = !keep && !online.isEmpty
        guard !online.isEmpty else { return }
        defer { if !Task.isCancelled { loadingRanges = false } }   // 被取消時由接手的那次決定

        let (found, failure) = await queryRanges(online)
        guard !Task.isCancelled else { return }
        guard !found.isEmpty else {
            if !keep, let failure { rangeError = DeviceModel.describe(failure) }
            return
        }
        let changed = !loadedTiles.isEmpty && loadedTiles != refs
        // .task 可能比 onAppear 先執行：重建前的時間、暫停要等查完才讀
        let resumeAt = sameDay ? current : (loadedDay == nil ? initialResume : nil)
        let stayPaused = resumePaused
        resumePaused = false
        rangesOf = found
        combineRanges()
        loadedDay = day
        loadedTiles = refs
        if keep {
            // 有變動才動播放中的影像：能只換一部分就只換一部分，不行就從同一個時間重新開始
            if !controller.isPlaying(sources), !controller.update(sources), let t = controller.currentTime { startOrSeek(t) }
            return
        }
        // 點書籤換過來的：直接跳到書籤的時間（中途又換了攝影機或日期就作廢）
        if let b = pendingBookmark {
            pendingBookmark = nil
            if b.camera == camera, zone.startOfDay(for: b.time) == day {
                let covered = b.isCovered(by: found[camera] ?? [])
                if !covered { withAnimation { bookmarkNotice = BookmarkNotice(text: Bookmark.missingText) } }
                if !ranges.isEmpty { startOrSeek(b.time, snap: !covered); return }
            }
        }
        if let t = pendingTime {
            pendingTime = nil
            if zone.startOfDay(for: t) == day, !ranges.isEmpty { playNearest(t); return }
        }
        if let resumeAt, !ranges.isEmpty {
            // 換頻道：新頻道在這個時間可能沒有錄影，沒有就跳到下一段
            startOrSeek(resumeAt, snap: changed)
            if stayPaused { controller.step() }
            return
        }
        guard let first = ranges.first else {
            nearby = (try? await device.connection.nearestRecordingDays(channelId: channelID, around: day)) ?? (nil, nil)
            return
        }
        // 從當日第一段錄影開始（今天則從 10 分鐘前開始）；錄影段從前一天開始時從當天 00:00 播
        var start = max(first.start, day)
        if isToday, let end = ranges.map(\.end).max() {
            start = max(start, min(end, Date()).addingTimeInterval(-600))
        }
        startOrSeek(start)
    }

    /// 同時查幾支攝影機當天的錄影範圍；查不到的不在結果裡
    private func queryRanges(_ refs: [CameraRef]) async -> (found: [CameraRef: [DVRConnection.RecordRange]], failure: (any Error)?) {
        let day = day
        return await withTaskGroup(of: (CameraRef, Result<[DVRConnection.RecordRange], any Error>).self) { group in
            for ref in refs {
                guard let conn = store.device(ref.deviceID)?.connection else { continue }
                group.addTask {
                    do { return (ref, .success(try await conn.recordRanges(channelId: ref.channelID, day: day))) } catch { return (ref, .failure(error)) }
                }
            }
            var found: [CameraRef: [DVRConnection.RecordRange]] = [:]
            var failure: (any Error)?
            for await (ref, result) in group {
                switch result {
                case .success(let r): found[ref] = r
                case .failure(let e): failure = e
                }
            }
            return (found, failure)
        }
    }

    private func combineRanges() {
        ranges = multi ? DVRConnection.RecordRange.merged(tiles.compactMap { rangesOf[$0] }) : rangesOf[camera] ?? []
    }

    // MARK: 多畫面

    /// 播放來源，依格子順序。分割時沒連線、那天沒有錄影的留空，不佔用 DVR 的連線
    private var sources: [(conn: DVRConnection, channelID: String)?] {
        guard multi else { return [(device.connection, channelID)] }
        return tiles.map { ref in
            guard let d = store.device(ref.deviceID), d.status == .online, rangesOf[ref]?.isEmpty != true else { return nil }
            return (d.connection, ref.channelID)
        }
    }

    /// 選取某一格：聲音、書籤、事件、下載都改成這一支
    private func select(_ ref: CameraRef) {
        guard let i = tiles.firstIndex(of: ref) else { return }
        camera = ref
        controller.setFocus(i)
    }

    /// 點沒選取的格子是選取；全畫面時點已選取的那格是顯示／隱藏控制列
    private func tapTile(_ ref: CameraRef) {
        let show = ref != camera || !barVisible
        select(ref)
        guard landscape else { return }
        withAnimation(.snappy) { showControls = show; barVisible = show }
    }

    /// 換成這幾支攝影機。留著的那幾支移到新的位置、繼續播
    private func setTiles(_ list: [CameraRef]) {
        guard !list.isEmpty, list != tiles else { return }
        var now: [CameraRef?] = tiles + Array(repeating: nil, count: MultiPlaybackController.maxTiles - tiles.count)
        for i in list.indices where now[i] != list[i] {
            guard let j = now.firstIndex(of: list[i]) else { continue }
            controller.swap(i, j)
            now.swapAt(i, j)
        }
        let old = tiles.firstIndex(of: camera) ?? 0
        let added = !Set(list).isSubset(of: tiles)
        tiles = list
        select(list.contains(camera) ? camera : list[min(old, list.count - 1)])
        if !multi { enlarged = false }
        // 只是移除：錄影範圍都有了，馬上更新畫面；有加入的等查完錄影範圍再開始播
        guard !added, controller.isActive, loadedDay == day else { return }
        loadedTiles = list
        combineRanges()
        if ranges.isEmpty { controller.stop() } else if !controller.isPlaying(sources), !controller.update(sources), let t = controller.currentTime { startOrSeek(t) }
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
        let list = shownRanges
        if snap, !list.contains(where: { $0.start <= t && t < $0.end }), let next = list.first(where: { $0.start > t }) {
            target = next.start
        }
        seekCount += 1
        if reopen { controller.stop() }
        controller.open(sources, focus: tiles.firstIndex(of: camera) ?? 0, mainStream: useMain, at: target)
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

    /// 左右滑切換：這台 DVR 的所有頻道，或自訂畫面的攝影機之間循環（離線的攝影機也可能有錄影）
    private func switchChannel(by step: Int) {
        let list = multi ? tiles : store.siblings(of: camera, nav: nav)   // 分割時放大一支：在這幾格之間換
        guard list.count > 1 else { return }
        let i = list.firstIndex(of: camera) ?? 0
        let next = list[(i + step + list.count) % list.count]
        if !multi { tiles = [next] }
        select(next)
    }

    private struct AutoHide: Hashable {
        let visible, playing, scrubbing, sheet, marking: Bool
        let action: Double
        let seek: Int
    }

    private struct QueryKey: Hashable {
        let channelID: String
        let day: Date
        let conn: ObjectIdentifier
        let online: Bool
    }

    private struct RangesKey: Hashable {
        struct Device: Hashable { let conn: ObjectIdentifier, online: Bool }
        let tiles: [CameraRef]
        let day: Date
        let reload: Int
        let devices: [Device?]
    }
}

/// 倍速（與畫質）選單。獨立成一個 View：播放時回放畫面每秒重算好幾次，選單跟著更新會點了沒反應
struct SpeedMenu: View, Equatable {
    let speed: Double
    var speeds: [Double] = [0.5, 1, 2, 4, 8, 16]
    /// nil 表示不提供選畫質
    var mainStream: Bool?
    let onSpeed: (Double) -> Void
    var onStream: (Bool) -> Void = { _ in }

    nonisolated static func == (a: Self, b: Self) -> Bool { a.speed == b.speed && a.mainStream == b.mainStream }

    var body: some View {
        Menu {
            Picker("速度", selection: Binding(get: { speed }, set: { onSpeed($0) })) {
                ForEach(speeds, id: \.self) { Text(Self.text($0)).tag($0) }
            }
            if let mainStream {
                Picker("畫質", selection: Binding(get: { mainStream }, set: { onStream($0) })) {
                    Text("流暢").tag(false)
                    Text("高畫質").tag(true)
                }
            }
        } label: {
            Text(Self.text(speed))
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("速度")
        .accessibilityValue(Self.text(speed))
    }

    private static func text(_ s: Double) -> String { s == 0.5 ? "0.5×" : "\(Int(s))×" }
}

/// 書籤按鈕的選單。獨立成一個 View：理由同 `DayCalendar`，播放時跟著更新會讓點選單沒反應
private struct BookmarkMenu: View, Equatable {
    let canAdd: Bool
    let onAdd: () -> Void
    let onList: () -> Void

    nonisolated static func == (a: Self, b: Self) -> Bool { a.canAdd == b.canAdd }

    var body: some View {
        Menu {
            Button(action: onAdd) { Label("加入書籤", systemImage: "plus") }.disabled(!canAdd)
            Button(action: onList) { Label("書籤清單", systemImage: "list.bullet") }
        } label: {
            Self.label
        }
    }

    static var label: some View {
        Label("書籤", systemImage: "bookmark")
            .labelStyle(.iconOnly)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(.rect)
    }
}

/// 彈出的月曆，按「選時間」換成滾輪。獨立成一個 View：播放時回放畫面每秒重算好幾次，月曆跟著更新會取消正在點的日期
private struct DayCalendar: View, Equatable {
    let day: Date
    /// 最晚可以選的日期（DVR 的今天）
    let latest: Date
    let timeZone: TimeZone
    /// 滾輪一開始停在哪個時間
    let start: Date
    /// 手機橫放：高度只夠放月曆，選時間的按鈕放旁邊
    let short: Bool
    let onPick: (Date) -> Void
    let onGo: (Date) -> Void
    @State private var wheels = false

    nonisolated static func == (a: Self, b: Self) -> Bool {   // start 每秒都在變，只有打開滾輪時才用到
        a.day == b.day && a.latest == b.latest && a.timeZone == b.timeZone && a.short == b.short
    }

    var body: some View {
        if wheels {
            TimeWheels(day: day, start: start, timeZone: timeZone, onBack: { wheels = false }, onGo: onGo)
        } else if short {
            HStack(spacing: 0) {
                picker
                Button { wheels = true } label: {
                    Label("選時間", systemImage: "clock").labelStyle(.iconOnly).font(.title3)
                        .foregroundStyle(Color.accentColor)   // 全畫面的控制項是白字，月曆是淺色底
                        .frame(width: 44, height: 44).contentShape(.rect)
                }
                .padding(.trailing, 8)
            }
        } else {
            VStack(spacing: 0) {
                picker
                Divider().padding(.horizontal, 16)
                Button { wheels = true } label: {
                    Label("選時間", systemImage: "clock").foregroundStyle(Color.accentColor).frame(maxWidth: .infinity, minHeight: 48).contentShape(.rect)
                }
            }
        }
    }

    private var picker: some View {
        DatePicker("日期", selection: Binding(get: { day }, set: onPick), in: ...latest, displayedComponents: .date)
            .datePickerStyle(.graphical)
            .labelsHidden()
            .environment(\.timeZone, timeZone)   // 以 DVR 時區選日期
            .environment(\.calendar, calendar)
            .frame(width: 320)
            .padding(8)
    }

    private var calendar: Calendar {
        var c = Calendar.current
        c.timeZone = timeZone
        return c
    }
}
