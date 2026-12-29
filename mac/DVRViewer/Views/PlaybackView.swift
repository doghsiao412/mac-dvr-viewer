import DVRKit
import SwiftUI

struct PlaybackView: View {
    @Environment(AppStore.self) private var store
    @State private var controller = MultiPlaybackController()
    /// 上次開始播放的格子組合與日期：只換選取的格子時不重新播放
    @State private var lastStart: StartKey?
    @State private var day = DVRTimeZone.device.today
    /// `day` 是以哪個時區算出的（換成 DVR 時區時保留日曆上的日期）
    @State private var dayZone = DVRTimeZone.device
    @State private var ranges: [DVRConnection.RecordRange] = []
    @State private var loadingRanges = false
    @State private var rangeError: String?
    @State private var nearby: (before: Date?, after: Date?) = (nil, nil)
    @State private var timelineScale = TimelineScale()  // 預設顯示 4 小時
    /// 回放固定使用主串流（錄影本身即主串流；實測主子串流幀率相同）
    private let mainStream = true
    @State private var aspect: VideoAspect = .fit
    @State private var showExport = false
    @State private var showCalendar = false
    /// 事件清單（移動偵測等），對象為目前所有格子的攝影機
    @State private var events: [EventListView.Item] = []
    @State private var loadingEvents = false
    @State private var eventLogDenied = false
    @State private var showEvents = false
    /// 時間軸上標記的下載範圍（起點／終點）
    @State private var markIn: Date?
    @State private var markOut: Date?
    /// 拖曳頻道經過的格子（還沒有攝影機時為 0）
    @State private var zooms = PlaybackZooms()
    @State private var dropTarget: Int?
    /// 全螢幕隱藏介面時，滑鼠移動才顯示標題列與控制列
    @State private var chrome = IdleHider()
    /// 逐字稿（右側面板；關閉後保留結果）
    @State private var transcript = TranscriptModel()
    @State private var showTranscript = false
    /// 書籤清單
    @State private var showBookmarks = false
    /// 點了書籤、等那一天的錄影範圍載入後要跳到的時間
    @State private var pendingBookmark: Bookmark?
    /// 手動輸入的時間在別天：等那一天的錄影範圍載入後再跳過去
    @State private var pendingTime: Date?
    /// 遞增時重新查詢錄影範圍（上次查詢失敗後再點書籤）
    @State private var reload = 0
    /// `ranges` 是哪支攝影機的
    @State private var lastRangesRef: CameraRef?

    private let speeds: [Double] = [0.5, 1, 2, 4, 8, 16]

    private struct QueryKey: Hashable { let ref: CameraRef?; let day: Date; let conn: ObjectIdentifier?; let grid: [CameraRef?]; let reload: Int }
    private struct StartKey: Equatable { let grid: [CameraRef?]; let day: Date }
    private struct EventKey: Hashable { let grid: [CameraRef?]; let day: Date; let conns: [ObjectIdentifier] }

    /// 選取頻道所屬 DVR 的時區：日期、時間軸、時間顯示都以它為準（與錄影畫面上的時間一致）
    private var playbackDevice: DeviceModel? { store.playbackRef.flatMap { store.device($0.deviceID) } }
    private var zone: DVRTimeZone { playbackDevice?.timeZone ?? .device }
    /// 顯示用的時區（該日 DVR 的時差）
    private var tz: TimeZone { zone.timeZone(for: day) }

    /// 標記的範圍（起點與終點都有時）
    private var markedRange: ClosedRange<Date>? {
        guard let a = markIn, let b = markOut, a != b else { return nil }
        return min(a, b)...max(a, b)
    }

    var body: some View {
        layoutBody
        .task(id: QueryKey(ref: store.playbackRef, day: day,
                           conn: store.playbackRef.flatMap { store.device($0.deviceID) }.map { ObjectIdentifier($0.connection) },
                           grid: store.playbackSlots, reload: reload)) {
            await loadRanges()
        }
        .task(id: EventKey(grid: store.playbackSlots, day: day,
                           conns: store.playbackSlots.compactMap { $0.flatMap { store.device($0.deviceID) }.map { ObjectIdentifier($0.connection) } })) {
            await loadEvents()
        }
        .onChange(of: day) { markIn = nil; markOut = nil }
        // 第一次顯示、換到另一個時區的 DVR、或連線後才讀到 DVR 時區：保留日曆上的日期
        .onChange(of: zone, initial: true) { _, new in
            guard new != dayZone else { return }
            day = new.sameCalendarDay(as: day, from: dayZone)
            dayZone = new
        }
        // Text(_:format:) 的時區取自環境（會蓋過格式本身的設定）：整個回放畫面以 DVR 時區顯示
        .environment(\.timeZone, tz)
        .onChange(of: tz, initial: true) { _, z in transcript.timeZone = z }
        .onChange(of: controller.currentTime) { _, t in if let t { followDay(t) } }
        .focusedSceneValue(\.playbackActions, playbackActions)
        #if DEBUG
        .onAppear { if UITestHarness.scene == "transcript" { showTranscript = true } }
        #endif
        .onChange(of: store.playbackFocus, initial: true) { _, i in controller.setFocus(i) }
        .onDisappear { controller.stop() }
        .onChange(of: store.volume, initial: true) { _, v in controller.setVolume(v) }
        .inspector(isPresented: $showTranscript) {
            TranscriptPanel(model: transcript, ref: store.playbackRef, name: { store.name(of: $0) },
                            markedRange: markedRange, current: controller.currentTime,
                            connection: store.playbackRef.flatMap { store.device($0.deviceID) }?.connection,
                            onPick: { ref, t in pickTranscriptLine(ref, t) })
                .inspectorColumnWidth(min: 300, ideal: 360, max: 520)
        }
        .sheet(isPresented: Bindable(store).choosingPlayback) {
            PlaybackCamerasSheet(cameras: store.visiblePlaybackSlots.compactMap { store.playbackSlots[$0] }) { setCameras($0) }.equatable()
        }
        .sheet(isPresented: $showExport) {
            if let ref = store.playbackRef {
                ExportSheet(ref: ref,
                            suggestedStart: markedRange?.lowerBound ?? controller.currentTime ?? ranges.first?.start ?? day,
                            suggestedEnd: markedRange?.upperBound,
                            ranges: ranges)
            }
        }
    }

    /// 標題列與時間軸放在畫面上下方，不遮住影像。
    /// 全螢幕隱藏介面時影像滿版，滑鼠移動才浮出標題列與控制列。
    @ViewBuilder private var layoutBody: some View {
        if store.chromeHidden {
            immersiveBody
        } else {
            normalBody
        }
    }

    /// 全螢幕時浮出的標題列佔用的高度
    static let immersiveHeaderHeight: CGFloat = 60

    private var immersiveBody: some View {
        video
            .ignoresSafeArea()
            // 玻璃控制列用「浮現」轉場出現與消失（淡入淡出會留下霧濛濛的殘影）
            .overlay(alignment: .top) {
                GlassEffectContainer {
                    if chrome.visible, !store.arrangingTiles {
                        header
                            .padding(.horizontal, 16).padding(.vertical, 8)
                            .glassEffect(.regular, in: .capsule)
                            .glassEffectTransition(.materialize)
                            .padding(.top, 12).padding(.horizontal, 16)
                            .onHover { chrome.pinned = $0 }
                    }
                }
            }
            .overlay(alignment: .bottom) {
                GlassEffectContainer {
                    if chrome.visible, !store.arrangingTiles {
                        controls
                            .glassEffect(.regular, in: .rect(cornerRadius: 24))
                            .glassEffectTransition(.materialize)
                            .padding(.horizontal, 16).padding(.bottom, 16)
                            .onHover { chrome.pinned = $0 }
                    }
                }
            }
            .animation(.easeInOut(duration: 0.25), value: chrome.visible)
            .background(Color.black)
            .onContinuousHover { _ in chrome.poke() }
            .onAppear { chrome.poke() }
            .onDisappear { chrome.stop() }
            // 彈出事件清單、下載視窗時不要隱藏
            .onChange(of: showEvents || showExport || showTranscript || showCalendar || showBookmarks || store.choosingPlayback) { _, open in chrome.pinned = open }
    }

    private var normalBody: some View {
        VStack(spacing: 8) {
            header
                .padding(.horizontal, 16).padding(.vertical, 8)
                .glassEffect(.regular, in: .capsule)
                .padding(.horizontal, 16).padding(.top, 8)
            video
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .padding(.horizontal, 16)
            controls
                .glassEffect(.regular, in: .rect(cornerRadius: 24))
                .padding(.horizontal, 16).padding(.bottom, 12)
        }
        // 外框跟隨淺色／深色模式；只有影像區是黑底
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - 上方：頻道與日期

    private var header: some View {
        HStack(spacing: 12) {
            if let ref = store.playbackRef {
                Label(store.name(of: ref), systemImage: "video").font(.headline)
                if let dev = store.device(ref.deviceID) {
                    Text(dev.config.name).foregroundStyle(.secondary)
                }
            } else {
                Text("還沒有選擇攝影機").foregroundStyle(.secondary)
            }
            Spacer()
            if let notice = playbackDevice?.timeZoneNotice {
                Label(notice, systemImage: "globe.asia.australia")
                    .font(.caption).foregroundStyle(.secondary)
                    .help("這台 DVR 的時區與這台 Mac 不同；回放的日期、時間軸、事件與下載的時間都以 DVR 的時區為準，與錄影畫面上的時間一致")
            }
            Button { shiftDay(-1) } label: { Image(systemName: "chevron.left") }
                .buttonStyle(.borderless)
                .help("前一天")
            PlaybackDatePicker(selection: $day, isPresented: $showCalendar, zone: zone) { jump(to: $0) }
            Button { shiftDay(1) } label: { Image(systemName: "chevron.right") }
                .buttonStyle(.borderless)
                .help("後一天")
                .disabled(day >= zone.today)
            Button("今天") { day = zone.today }
                .buttonStyle(.glass)
        }
    }

    // MARK: - 影像

    /// 同步回放：點格子選取（時間軸、聲音、截圖以選取的格子為準），雙擊放大
    private var video: some View {
        // 從畫面移除的攝影機，下次加回來時從原本大小開始
        let shown = Set(store.playbackSlots.compactMap { $0 })
        return ArrangeableGrid(columns: 0, slots: store.playbackZoomed ? [store.playbackFocus] : store.visiblePlaybackSlots,
                        refs: store.playbackSlots, onMove: movePlayback) { playbackTile($0) }
            .overlay { if store.visiblePlaybackSlots.isEmpty { empty } }
            .onChange(of: shown) { _, s in zooms.keep(s) }
            #if DEBUG
            .background(UITestHarness.GridProbe())
            #endif
            .background(Color.black)
            .overlay { videoStatus }
            .overlay(alignment: .topLeading) {
                if store.playbackZoomed {
                    Button { store.togglePlaybackEnlarge() } label: {
                        Image(systemName: "chevron.backward")
                            .font(.body.weight(.semibold))
                            .frame(width: 22, height: 22)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .controlSize(.large)
                    .help("返回全部畫面（也可再雙擊畫面）")
                    .accessibilityLabel("返回全部畫面")
                    .padding(12)
                    // 全螢幕時滑鼠一動，標題列就會浮出來蓋住這個按鈕
                    .padding(.top, store.chromeHidden ? Self.immersiveHeaderHeight : 0)
                }
            }
    }

    /// 只有一支攝影機：載入中、播放結束等狀態直接顯示在影像上
    private var solo: Bool { store.visiblePlaybackSlots.count == 1 }

    /// 還沒有攝影機
    private var empty: some View {
        PlaybackEmptyPrompt { store.choosingPlayback = true }
            .overlay { Rectangle().strokeBorder(dropTarget == 0 ? Color.accentColor : .clear, lineWidth: 2) }
            .dropDestination(for: String.self) { items, _ in
                guard let t = items.first, let r = CameraRef(token: t) else { return false }
                store.showInPlayback(r)
                return true
            } isTargeted: { dropTarget = $0 ? 0 : nil }
    }

    /// 套用「選擇攝影機」視窗的結果。留著的那幾支移到新的位置、繼續播，不重新載入
    private func setCameras(_ list: [CameraRef]) {
        guard !list.isEmpty, list != store.visiblePlaybackSlots.compactMap({ store.playbackSlots[$0] }) else { return }
        var now = store.playbackSlots
        for i in list.indices where now.indices.contains(i) && now[i] != list[i] {
            guard let j = now.firstIndex(of: list[i]) else { continue }
            controller.swap(i, j)
            now.swapAt(i, j)
        }
        store.setPlayback(list)
        controller.setFocus(store.playbackFocus)
    }

    private func movePlayback(_ from: Int, _ to: Int) {
        guard store.playbackSlots.indices.contains(from), let ref = store.playbackSlots[from] else { return }
        let playing = lastStart?.grid == store.playbackSlots
        controller.swap(from, to)   // 影像與聲音跟著格子走
        store.assignPlayback(ref, to: to)
        // 只是換位置：記成已開始播放的組合，不要停掉重新載入
        if playing, let d = lastStart?.day { lastStart = StartKey(grid: store.playbackSlots, day: d) }
        controller.setFocus(to)
    }

    private func playbackTile(_ i: Int) -> some View {
        PlaybackTile(index: i,
                     ref: store.playbackSlots[i],
                     sub: controller.subs[i], zooms: zooms, aspect: aspect, solo: solo, dropTarget: $dropTarget,
                     onAspect: { aspect = $0 }) { snapshot() }
            .equatable()
    }

    @ViewBuilder private var videoStatus: some View {
        if store.playbackRef == nil {
            EmptyView()
        } else if loadingRanges {
            ProgressView("查詢錄影中…")
                .padding(16)
                .videoStatusBackground(RoundedRectangle(cornerRadius: 16))
        } else if let e = rangeError {
            message("查詢錄影失敗", e, "exclamationmark.triangle")
        } else if ranges.isEmpty {
            ZStack {
                // 蓋掉上一支攝影機或前一天留下的畫面（其他攝影機可能還在播，不能蓋）
                if solo { Color.black }
                noRecordingView
            }
        } else if solo {
            switch controller.phase {
            case .loading: ProgressView().padding(14).videoStatusBackground(Circle())
            case .ended: message("播放結束", "點選時間軸繼續播放其他時段", "stop.circle")
            case .failed(let e): message("播放錯誤", e, "exclamationmark.triangle")
            case .idle: message("點選時間軸開始播放", "", "hand.tap")
            default: EmptyView()
            }
        }
    }

    /// 當天無錄影：提示並提供前後最接近、有錄影的日期
    private var noRecordingView: some View {
        VStack(spacing: 8) {
            Image(systemName: "calendar.badge.exclamationmark").font(.title)
            Text("DVR 在這一天沒有此攝影機的錄影").font(.headline)
            Text(day, format: .dateTime.year().month().day().weekday().inZone(tz))
                .font(.caption).foregroundStyle(.secondary)
            if nearby.before != nil || nearby.after != nil {
                HStack(spacing: 10) {
                    if let b = nearby.before {
                        Button { day = b } label: {
                            Label { Text(b, format: .dateTime.month().day().inZone(tz)) } icon: { Image(systemName: "chevron.left") }
                        }
                        .help("前往前一個有錄影的日期")
                    }
                    if let a = nearby.after {
                        Button { day = a } label: {
                            Label { Text(a, format: .dateTime.month().day().inZone(tz)) } icon: { Image(systemName: "chevron.right") }
                        }
                        .labelStyle(.titleAndIcon)
                        .environment(\.layoutDirection, .rightToLeft)
                        .help("前往下一個有錄影的日期")
                    }
                }
                .buttonStyle(.glassProminent)
                .controlSize(.small)
                Text("最接近且有錄影的日期").font(.caption2).foregroundStyle(.secondary)
            } else {
                Text("這台攝影機目前在 DVR 上沒有任何錄影").font(.caption)
            }
        }
        .padding(20)
        .videoStatusBackground(RoundedRectangle(cornerRadius: 20))
    }

    private func message(_ title: String, _ detail: String, _ symbol: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol).font(.title)
            Text(title).font(.headline)
            if !detail.isEmpty { Text(detail).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center) }
        }
        .padding(18)
        .videoStatusBackground(RoundedRectangle(cornerRadius: 20))
    }

    // MARK: - 下方：時間軸與控制

    private var controls: some View {
        VStack(spacing: 4) {
            PlaybackTimeline(controller: controller, day: day, timeZone: tz, ranges: ranges, scale: timelineScale,
                           markIn: markIn, markOut: markOut,
                           markers: events.filter { $0.ref == store.playbackRef && $0.event.source == .log }.map(\.event.start),
                           bookmarks: store.bookmarks.times(of: store.playbackRef),
                           onSelect: { a, b in markIn = a; markOut = b }) { t in
                startOrSeek(t)
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)

            // 左右兩側等寬，中間的播放鍵因此正好落在面板（與時間軸）正中央
            HStack(spacing: 16) {
                HStack(spacing: 14) {
                    timeInfo
                    Divider().frame(height: 28)
                    playbackOptions
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .disabled(noRecording)

                transport.fixedSize().disabled(noRecording)

                // 只建立一套工具列。ViewThatFits 會建立、量測兩套帶有 Menu 的控制項，
                // 選單追蹤期間容易反覆觸發原生控制項與 SwiftUI 的尺寸計算。
                GeometryReader { geometry in
                    toolButtons(labels: geometry.size.width >= 560, zoom: geometry.size.width >= 290)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                }
                .frame(maxWidth: .infinity)
                .frame(height: 44)
            }
            // 隱藏的快捷鍵（I／O 標記起點、終點；B 加入書籤）
            .background {
                Group {
                    Button("") { setMark(in: true) }.keyboardShortcut("i", modifiers: [])
                    Button("") { setMark(in: false) }.keyboardShortcut("o", modifiers: [])
                    Button("") { addBookmark() }.keyboardShortcut("b", modifiers: [])
                    Button("") { showExport = true }.keyboardShortcut("d")
                    Button("") { snapshot() }.keyboardShortcut("s", modifiers: [.command, .option])
                }
                .disabled(noRecording)
                .opacity(0).accessibilityHidden(true)
            }
            // 選單列的快捷鍵要先打開過「播放」選單才會生效，所以這裡也掛一份（視窗會先收到，不會觸發兩次）
            .background {
                Group {
                    Button("") { showCalendar = true }.keyboardShortcut("j")
                    Button("") { showBookmarks.toggle() }.keyboardShortcut("b", modifiers: [.command, .option])
                }
                .disabled(store.playbackRef == nil)
                .opacity(0).accessibilityHidden(true)
            }
            .buttonStyle(.borderless)
            .padding(.horizontal, 16)
            .padding(.bottom, 12)
        }
    }

    /// 沒有可播放的錄影：播放控制停用。書籤清單不停用，才能跳到其他日期
    private var noRecording: Bool { store.playbackRef == nil || ranges.isEmpty }

    /// 左側：目前時間與圖例／標記範圍
    private var timeInfo: some View {
        VStack(alignment: .leading, spacing: 2) {
            PlaybackTimeDisplay(controller: controller, timeZone: tz)
            if markIn != nil || markOut != nil {
                markSummary
            } else {
                legend
            }
        }
        .frame(minWidth: 120, alignment: .leading)
        .fixedSize()
    }

    /// 左側：逐格、聲音、倍速
    private var playbackOptions: some View {
        HStack(spacing: 12) {
            Button { controller.step() } label: { Image(systemName: "forward.frame") }
                .help("逐格（.）").keyboardShortcut(".", modifiers: [])
                .accessibilityLabel("逐格")
            Button { togglePlaybackAudio() } label: {
                Image(systemName: controller.audioOn ? "speaker.wave.2.fill" : "speaker.slash")
                    .frame(width: 20)
            }
            .help(controller.audioOn ? "關閉聲音" : "開啟聲音（只在 1× 播放時輸出）")
            .accessibilityLabel(controller.audioOn ? "關閉聲音" : "開啟聲音")
            if controller.audioOn {
                Slider(value: Binding(get: { store.volume }, set: { store.volume = $0 }), in: 0...1)
                    .frame(width: 70)
                    .help("音量")
            }
            Menu {
                ForEach(speeds, id: \.self) { s in
                    Button(Self.speedText(s)) { controller.setSpeed(s) }
                }
            } label: {
                Text(Self.speedText(controller.speed)).monospacedDigit()
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("播放速度（>4× 只顯示關鍵幀）")
            .accessibilityLabel("播放速度 \(Self.speedText(controller.speed))")
        }
        .fixedSize()
    }

    private static func speedText(_ s: Double) -> String {
        s == 0.5 ? "0.5×" : "\(Int(s))×"
    }

    /// 中間：倒退、播放、前進（左右對稱）
    private var transport: some View {
        HStack(spacing: 20) {
            Button { controller.skip(-10) } label: { Image(systemName: "gobackward.10").font(.title2) }
                .help("倒退 10 秒").keyboardShortcut(.leftArrow, modifiers: [])
                .accessibilityLabel("倒退 10 秒")
            Button { togglePlay() } label: {
                Image(systemName: controller.isPaused || controller.phase == .idle || controller.phase == .ended ? "play.fill" : "pause.fill")
                    .font(.title2)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.borderedProminent)   // 放在玻璃控制面板上：用實心填色，不疊玻璃
            .buttonBorderShape(.circle)
            .help("播放／暫停（空白鍵）")
            .keyboardShortcut(.space, modifiers: [])
            .accessibilityLabel(isPlaying ? "暫停" : "播放")
            Button { controller.skip(10) } label: { Image(systemName: "goforward.10").font(.title2) }
                .help("前進 10 秒").keyboardShortcut(.rightArrow, modifiers: [])
                .accessibilityLabel("前進 10 秒")
        }
    }

    /// 右側：時間軸縮放、事件、書籤、標記、截圖、下載（空間不足時只顯示圖示）
    private func toolButtons(labels: Bool, zoom: Bool) -> some View {
        HStack(spacing: labels ? 14 : 10) {
            Group {
            if zoom {
                TimelineZoomControls(scale: timelineScale)
                Divider().frame(height: 20)
            } else {
                // 視窗很窄時放不下，會把下載等按鈕擠出面板：收起縮放按鈕（滾輪、捏合與 ⌘＋／⌘－ 仍可縮放）
                TimelineZoomControls(scale: timelineScale).fixedSize()
                    .opacity(0).allowsHitTesting(false).accessibilityHidden(true).frame(width: 0)
            }
            Button { showEvents.toggle() } label: { toolLabel("事件", "list.bullet.rectangle", labels) }
                .help("移動偵測等事件清單（E）")
                .keyboardShortcut("e", modifiers: [])
                .popover(isPresented: $showEvents, arrowEdge: .top) {
                    EventListView(items: events, loading: loadingEvents, timeZone: tz,
                                  multiCamera: store.visiblePlaybackSlots.count > 1,
                                  logDenied: eventLogDenied,
                                  name: { store.name(of: $0) },
                                  current: controller.currentTime,
                                  onPick: { pickEvent($0) })
                }
            }
            .disabled(noRecording)
            Button { showBookmarks.toggle() } label: { toolLabel("書籤", "bookmark", labels) }
                .help("書籤清單（⌥⌘B）；播放中按 B 直接在目前時間加入書籤")
                .popover(isPresented: $showBookmarks, arrowEdge: .top) {
                    BookmarkListView(ref: store.playbackRef, canAdd: bookmarkTime != nil,
                                     onAdd: { addBookmark(toast: false) }, onPick: { pickBookmark($0) })
                }
            Group {
            Menu {
                Button("設為起點（I）") { setMark(in: true) }
                Button("設為終點（O）") { setMark(in: false) }
                Divider()
                Button("清除標記") { markIn = nil; markOut = nil }
                    .disabled(markIn == nil && markOut == nil)
            } label: {
                // 選單的標籤在只顯示圖示時會被省略：直接放圖示
                toolLabel("標記", "timeline.selection", labels)
            }
            // 用按鈕樣式的選單：無邊框選單在只顯示圖示時會把圖示省略
            .menuStyle(.button)
            .buttonStyle(.borderless)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("標記下載範圍：播放到開頭按 I、到結尾按 O；或按住 Shift 在時間軸上拖曳")
            Button { showTranscript.toggle() } label: { toolLabel("逐字稿", "text.quote", labels) }
                .help("把這段錄影的對話轉成文字（T）")
                .keyboardShortcut("t", modifiers: [])
            Button { snapshot() } label: { toolLabel("截圖", "camera", labels) }
                .help("截圖")
            Button { showExport = true } label: { toolLabel("下載", "arrow.down.circle", labels) }
                .help("下載錄影（⌘D）")
            }
            .disabled(noRecording)
        }
        .fixedSize()
    }

    @ViewBuilder private func toolLabel(_ title: String, _ symbol: String, _ withText: Bool) -> some View {
        if withText {
            Label(title, systemImage: symbol).labelStyle(.titleAndIcon)
        } else {
            Label(title, systemImage: symbol).labelStyle(.iconOnly)
        }
    }

    /// 標記的下載範圍
    private var markSummary: some View {
        HStack(spacing: 4) {
            Image(systemName: "timeline.selection").foregroundStyle(RecordTimeline.markColor)
            Group {
                if let r = markedRange {
                    Text("\(r.lowerBound.formatted(.dateTime.hour().minute().second().inZone(tz)))–\(r.upperBound.formatted(.dateTime.hour().minute().second().inZone(tz)))（\(EventListView.duration(r.upperBound.timeIntervalSince(r.lowerBound)))）")
                } else if let a = markIn {
                    Text("起點 \(a.formatted(.dateTime.hour().minute().second().inZone(tz)))，再按 O 設終點")
                } else if let b = markOut {
                    Text("終點 \(b.formatted(.dateTime.hour().minute().second().inZone(tz)))，再按 I 設起點")
                }
            }
            .font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            Button { markIn = nil; markOut = nil } label: { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .help("清除標記")
        }
    }

    private var legend: some View {
        HStack(spacing: 8) {
            ForEach(Array(Set(ranges.map { $0.type.uppercased() })).sorted(), id: \.self) { t in
                HStack(spacing: 3) {
                    RoundedRectangle(cornerRadius: 2).fill(RecordTimeline.color(t)).frame(width: 10, height: 8)
                    Text(Self.typeName(t)).font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    static func typeName(_ t: String) -> String { TimelineStyle.typeName(t) }

    // MARK: - 動作

    private func setMark(in isIn: Bool) {
        guard let t = controller.currentTime else { return }
        if isIn { markIn = t } else { markOut = t }
    }

    /// 可以加書籤的播放時間（換到別的日期、還沒開始播放時沒有）
    private var bookmarkTime: Date? {
        guard !noRecording, let t = controller.currentTime, zone.isSameDay(t, day) else { return nil }
        return t
    }

    /// 在目前的播放時間加入書籤（以選取的格子為準）
    @discardableResult private func addBookmark(toast: Bool = true) -> Bookmark? {
        guard let ref = store.playbackRef, let t = bookmarkTime else { return nil }
        let r = store.bookmarks.add(ref, at: t)
        if toast || r.bookmark == nil { store.showToast(store.message(r)) }
        return r.bookmark
    }

    /// 點書籤：選取那支攝影機、換到那一天，再跳到書籤的時間
    private func pickBookmark(_ b: Bookmark) {
        store.showInPlayback(b.camera, replacing: !store.canAddPlayback)   // 還放得下就加進來，滿了才換掉選取的那支
        // 時區一起換好，下面算的日期才不會再被「保留日曆日期」改掉
        dayZone = zone
        let d = zone.startOfDay(for: b.time)
        if d == day, lastStart == StartKey(grid: store.playbackSlots, day: d), !loadingRanges, b.isCovered(by: ranges),
           lastRangesRef == b.camera {
            playBookmark(b)
            return
        }
        pendingBookmark = b
        pendingTime = nil
        day = d
        reload += 1
    }

    /// 手動輸入的時間：換到那一天，再跳到那一秒
    private func jump(to t: Date) {
        guard store.playbackRef != nil else { return }
        let d = zone.startOfDay(for: t)
        // 今天的錄影清單是打開時查的：找不到就重新查一次，可能是之後才錄的
        if d == day, lastStart == StartKey(grid: store.playbackSlots, day: d), !loadingRanges, lastRangesRef == store.playbackRef,
           d != zone.today || ranges.playable(near: t)?.exact == true {
            playTyped(t)
            return
        }
        pendingTime = t
        pendingBookmark = nil
        day = d
        reload += 1
    }

    /// 錄影範圍已載入：跳到輸入的時間。那個時間沒有錄影就播最接近的一段，並說明實際從幾點開始
    private func playTyped(_ t: Date) {
        guard let p = ranges.playable(near: t) else { return }   // 這一天完全沒有錄影：畫面上已經有說明
        if !p.exact { store.showToast("這個時間沒有錄影，改從 \(p.time.formatted(.dateTime.hour().minute().second().inZone(tz))) 播放") }
        startOrSeek(p.time, snap: false)
    }

    /// 錄影範圍已載入：跳到書籤。那段錄影已被 DVR 覆寫時提示，改播之後最近的一段
    private func playBookmark(_ b: Bookmark) {
        let covered = b.isCovered(by: ranges)
        if !covered { store.showToast(Bookmark.missingText) }
        startOrSeek(b.time, snap: !covered)
    }

    /// 查詢目前各格攝影機在這一天的事件
    private func loadEvents() async {
        let refs = Array(Set(store.playbackSlots.compactMap { $0 }))
        events = []
        guard !refs.isEmpty else { return }
        loadingEvents = true
        defer { loadingEvents = false }
        var out: [EventListView.Item] = []
        var denied = false
        for (devID, group) in Dictionary(grouping: refs, by: \.deviceID) {
            guard let dev = store.device(devID) else { continue }
            let ev = await dev.connection.events(channelIds: group.map(\.channelID), day: day)
            guard !Task.isCancelled else { return }
            if await dev.connection.alarmLogDenied { denied = true }
            out += ev.map { EventListView.Item(ref: CameraRef(deviceID: devID, channelID: $0.channelId), event: $0) }
        }
        events = out.sorted { $0.event.start < $1.event.start }
        eventLogDenied = denied
    }

    /// 點事件：選取該攝影機的格子並跳到事件時間
    private func pickEvent(_ item: EventListView.Item) {
        if let i = store.playbackSlots.firstIndex(of: item.ref) {
            store.focusPlayback(i)
        }
        // 事件錄影從開頭播；日誌事件（連續錄影中）提早 3 秒
        let t = item.event.source == .log ? item.event.start.addingTimeInterval(-3) : item.event.start
        startOrSeek(t, snap: false)
    }

    private func togglePlaybackAudio() {
        controller.setAudio(!controller.audioOn)
    }

    /// 播放時間跨過午夜（往後播到隔天，或倒退到前一天）：日期直接換過去。
    /// 先把「已開始播放的組合」記成新的一天，載入時只更新錄影範圍，所有格子繼續播、不中斷
    private func followDay(_ t: Date) {
        guard controller.phase == .playing, lastStart?.day == day,
              !zone.isSameDay(t, day) else { return }
        let d = zone.startOfDay(for: t)
        lastStart = StartKey(grid: store.playbackSlots, day: d)
        day = d
    }

    private func shiftDay(_ d: Int) {
        day = zone.day(day, adding: d)
    }

    private func loadRanges() async {
        let key = StartKey(grid: store.playbackSlots, day: day)
        // 只換選取的格子（同一組頻道、同一天）：重新查錄影範圍，不重新播放
        var restart = key != lastStart
        // 同一天內換格子裡的頻道：從目前播放的時間接著播
        let resumeAt = restart && lastStart?.day == day ? controller.currentTime : nil
        // 播放中加入或移除一支：其他幾支繼續播，不必全部重新載入
        if restart, lastStart?.day == day, pendingBookmark == nil, pendingTime == nil, controller.update(sources) {
            restart = false
            lastStart = key
        }
        if restart { controller.stop() }
        ranges = []
        rangeError = nil
        nearby = (nil, nil)
        guard let ref = store.playbackRef, let dev = store.device(ref.deviceID) else { return }
        loadingRanges = true
        defer { loadingRanges = false }
        do {
            let r = try await dev.connection.recordRanges(channelId: ref.channelID, day: day)
            guard !Task.isCancelled else { return }
            ranges = r
            lastRangesRef = ref
            // 點書籤換過來的：直接跳到書籤的時間（中途又換了攝影機或日期就作廢）
            if let b = pendingBookmark {
                pendingBookmark = nil
                if !r.isEmpty, b.camera == ref, zone.startOfDay(for: b.time) == day {
                    lastStart = key
                    playBookmark(b)
                    return
                }
            }
            if let t = pendingTime {
                pendingTime = nil
                if !r.isEmpty, zone.startOfDay(for: t) == day {
                    lastStart = key
                    playTyped(t)
                    return
                }
            }
            if r.isEmpty {
                nearby = (try? await dev.connection.nearestRecordingDays(channelId: ref.channelID, around: day)) ?? (nil, nil)
            }
            guard restart else { return }
            lastStart = key
            if let resumeAt { startOrSeek(resumeAt); return }
            // 自動從當日第一段錄影開始（今天則從 10 分鐘前開始）；錄影段從前一天開始時從當天 00:00 播
            if let first = r.first {
                var start = max(first.start, day)
                if day == zone.today, let last = r.last {
                    start = max(start, min(last.end, Date()).addingTimeInterval(-600))
                }
                startOrSeek(start)
            }
        } catch {
            if !Task.isCancelled { rangeError = DeviceModel.describe(error) }
        }
    }

    /// 點逐字稿的句子：先選取該攝影機的格子，再跳到該句前 1 秒
    private func pickTranscriptLine(_ ref: CameraRef, _ t: Date) {
        if let i = store.playbackSlots.firstIndex(of: ref) { store.focusPlayback(i) }
        startOrSeek(t.addingTimeInterval(-1), snap: false)
    }

    /// 各格的影像來源（設備已移除的當成空格）
    private var sources: [(conn: DVRConnection, channelID: String)?] {
        store.playbackSlots.map { r in
            guard let r, let dev = store.device(r.deviceID) else { return nil }
            return (dev.connection, r.channelID)
        }
    }

    private func startOrSeek(_ t: Date, reopen: Bool = false, snap: Bool = true) {
        #if DEBUG
        if !UITestHarness.streams { return }   // 版面測試：不播放影像
        #endif
        // 點到沒有錄影的空白處：跳到下一段錄影的開頭
        var target = t
        if snap, !ranges.contains(where: { $0.start <= t && t < $0.end }), let next = ranges.first(where: { $0.start > t }) {
            target = next.start
        }
        if reopen { controller.stop() }
        let sources = sources
        guard sources.contains(where: { $0 != nil }) else { return }
        lastStart = StartKey(grid: store.playbackSlots, day: day)
        #if DEBUG
        UITestHarness.playbackStarts += 1
        #endif
        controller.open(sources, focus: store.playbackFocus, mainStream: mainStream, at: target)
    }

    private var isPlaying: Bool {
        !(controller.isPaused || controller.phase == .idle || controller.phase == .ended)
    }

    /// 給選單列「播放」選單用的操作
    private var playbackActions: PlaybackActions? {
        guard store.mode == .playback, store.playbackRef != nil else { return nil }
        return PlaybackActions(
            isPlaying: isPlaying, speed: controller.speed, speeds: speeds, audioOn: controller.audioOn,
            togglePlay: { togglePlay() }, skip: { controller.skip($0) }, step: { controller.step() },
            setSpeed: { controller.setSpeed($0) }, toggleAudio: { togglePlaybackAudio() },
            toggleEvents: { showEvents.toggle() }, toggleTranscript: { showTranscript.toggle() },
            addBookmark: { addBookmark() }, toggleBookmarks: { showBookmarks.toggle() }, jumpToTime: { showCalendar = true },
            markIn: { setMark(in: true) }, markOut: { setMark(in: false) },
            clearMarks: { markIn = nil; markOut = nil },
            snapshot: { snapshot() }, download: { showExport = true })
    }

    private func togglePlay() {
        switch controller.phase {
        case .idle, .ended, .failed:
            if let t = controller.currentTime ?? ranges.first?.start { startOrSeek(t) }
        default:
            controller.togglePause()
        }
    }

    private func snapshot() {
        guard let ref = store.playbackRef else { return }
        store.saveSnapshot(controller.renderer.lastPixelBuffer, name: store.name(of: ref) + "-回放",
                           time: controller.renderer.lastTime, timeZone: tz)
    }
}

/// 播放位置每秒更新多次：只讓時間文字與時間軸觀察它，避免整頁和選單持續重建。
private struct PlaybackTimeDisplay: View {
    let controller: MultiPlaybackController
    let timeZone: TimeZone

    var body: some View {
        if let t = controller.currentTime {
            Text(t, format: .dateTime.hour().minute().second().inZone(timeZone))
                .font(.title3.monospacedDigit().weight(.semibold))
            Text(t, format: .dateTime.year().month().day().inZone(timeZone))
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}

private struct PlaybackTimeline: View {
    let controller: MultiPlaybackController
    let day: Date
    let timeZone: TimeZone
    let ranges: [DVRConnection.RecordRange]
    let scale: TimelineScale
    let markIn: Date?
    let markOut: Date?
    let markers: [Date]
    let bookmarks: [Date]
    let onSelect: (Date, Date) -> Void
    let onSeek: (Date) -> Void

    var body: some View {
        RecordTimeline(day: day, ranges: ranges, current: controller.currentTime, scale: scale,
                       timeZone: timeZone, markIn: markIn, markOut: markOut, markers: markers, bookmarks: bookmarks,
                       onSelect: onSelect, onSeek: onSeek)
    }
}

private struct PlaybackEmptyPrompt: View {
    let onChoose: () -> Void

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "rectangle.3.group").font(.title)
            Button("選擇攝影機…", action: onChoose)
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            Text("也可以點選左側頻道，或拖曳到這裡").font(.caption)
        }
        .foregroundStyle(.white.opacity(0.7))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: 0.08))
    }
}

/// 每支攝影機的縮放。放在格子外面，進出全螢幕、只看一支再回來時才會保留；
/// 用 @Observable，縮放時只重畫格子，不必重算整個回放畫面
@MainActor
@Observable
private final class PlaybackZooms {
    private var zooms: [CameraRef: VideoZoom] = [:]

    subscript(_ ref: CameraRef) -> VideoZoom {
        get { zooms[ref] ?? VideoZoom() }
        set { zooms[ref] = newValue == VideoZoom() ? nil : newValue }
    }

    func keep(_ refs: Set<CameraRef>) { zooms = zooms.filter { refs.contains($0.key) } }
}

/// 回放畫面的一格。獨立成一個 View：播放時回放畫面每秒重算好幾次，右鍵選單跟著重建會取消正在點的項目
private struct PlaybackTile: View, Equatable {
    let index: Int
    let ref: CameraRef?
    let sub: PlaybackController
    let zooms: PlaybackZooms
    let aspect: VideoAspect
    /// 畫面上只有這一支：載入中等狀態由回放畫面顯示
    let solo: Bool
    @Binding var dropTarget: Int?
    let onAspect: (VideoAspect) -> Void
    let onSnapshot: () -> Void
    @Environment(AppStore.self) private var store

    /// 倍率按鈕避開返回按鈕，全螢幕時再避開浮出的標題列
    private var badgeInset: EdgeInsets {
        let onTop = store.playbackZoomed || (store.autoFrames[index]?.minY ?? 0) < PlaybackView.immersiveHeaderHeight
        return EdgeInsets(top: store.chromeHidden && onTop ? PlaybackView.immersiveHeaderHeight : 0,
                          leading: store.playbackZoomed ? 48 : 0, bottom: 0, trailing: 0)
    }

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.index == b.index && a.ref == b.ref && a.sub === b.sub && a.aspect == b.aspect && a.solo == b.solo
    }

    var body: some View {
        ZStack {
            if let ref {
                ZoomableSurface(renderer: sub.renderer, aspect: aspect, zoom: Binding(get: { zooms[ref] }, set: { zooms[ref] = $0 }), badgeInset: badgeInset)
                    .overlay(alignment: .bottomLeading) {
                        Text(store.name(of: ref)).font(.caption).fontWeight(.medium)
                            .videoLabelStyle().padding(6)
                    }
                    .overlay {
                        if !solo {
                            if sub.phase == .loading { ProgressView().controlSize(.small).padding(10).videoStatusBackground(Circle()) }
                            if case .failed(let e) = sub.phase {
                                Label("無法播放", systemImage: "exclamationmark.triangle").font(.caption)
                                    .padding(8).videoStatusBackground(Capsule()).help(e)
                            }
                        }
                    }
            }
        }
        .overlay {
            Rectangle().strokeBorder(dropTarget == index ? Color.accentColor
                                     : (store.playbackFocus == index && !solo && !store.playbackZoomed ? Color.accentColor.opacity(0.8) : .clear), lineWidth: 2)
        }
        .contentShape(Rectangle())
        // 單擊立即選取，不等雙擊判定（與即時影像相同）
        .onTapGesture(count: 2) { if !solo { store.focusPlayback(index); store.togglePlaybackEnlarge() } }
        .simultaneousGesture(TapGesture().onEnded { if store.playbackFocus != index { store.focusPlayback(index) } })
        // 從左側拖曳頻道到這一格（已在別格時對調）
        .dropDestination(for: String.self) { items, _ in
            guard let t = items.first, let r = CameraRef(token: t) else { return false }
            // 新的攝影機加進來，不換掉原本的
            if !store.playbackSlots.contains(r) { store.showInPlayback(r) } else { store.assignPlayback(r, to: index) }
            return true
        } isTargeted: { on in
            if on { dropTarget = index } else if dropTarget == index { dropTarget = nil }
        }
        .contextMenu {
            if let ref {
                if !solo {
                    Button(store.playbackZoomed ? "顯示全部畫面" : "放大") { store.focusPlayback(index); store.togglePlaybackEnlarge() }
                }
                Button("截圖") { store.focusPlayback(index); onSnapshot() }
                if zooms[ref].isZoomed { Button("還原畫面大小") { withAnimation(.snappy) { zooms[ref] = VideoZoom() } } }
                Picker("畫面比例", selection: Binding(get: { aspect }, set: { onAspect($0) })) {
                    ForEach(VideoAspect.allCases) { Text($0.title).tag($0) }
                }
                Divider()
                if !solo, !store.playbackZoomed {
                    Button("調整位置", systemImage: "hand.draw") { withAnimation(.snappy) { store.arrangingTiles = true } }
                }
                Button("從畫面移除") { store.removeFromPlayback(index) }
            }
        }
    }
}
