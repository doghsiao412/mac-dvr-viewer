import DVRKit
import SwiftUI

/// 監控牆：全螢幕多分割、自動輪播、放大單一攝影機、回看。
///
/// 整面牆是一個可對焦的元件，選取框自己畫：幾秒沒操作就把選取框、名稱與提示全部收起來，只留影像。
struct MonitorView: View {
    let source: WallSource

    private enum Screen: Equatable { case wall, camera(CameraRef), lookback(CameraRef, Bookmark? = nil) }

    @Environment(TVStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(TVSettings.capacity) private var capacitySetting = 0
    @AppStorage(TVSettings.labels) private var alwaysLabels = false
    @AppStorage(TVSettings.patrol) private var patrolSeconds = TVSettings.defaultPatrol
    @AppStorage(TVSettings.autoReturn) private var autoReturn = TVSettings.defaultAutoReturn
    @AppStorage(TVSettings.pixelShift) private var pixelShift = true
    @AppStorage(TVSettings.night) private var night = NightDimming.off
    @AppStorage(TVSettings.nightFrom) private var nightFrom = TVSettings.defaultNightFrom
    @AppStorage(TVSettings.nightTo) private var nightTo = TVSettings.defaultNightTo

    @State private var screen = Screen.wall
    @State private var page = 0
    @State private var selected = 0
    /// 輪播前先在背景連好的下一頁
    @State private var preloaded: Int?
    @State private var patrolPaused = false
    @State private var liveLimited = false
    /// 最近一次操作；`awake` 時顯示選取框、名稱與提示
    @State private var lastInput = Date()
    @State private var awake = true
    /// 每分鐘更新：位移、夜間調暗、時鐘
    @State private var now = Date()
    @State private var hot = ProcessInfo.processInfo.thermalState.isHot
    @State private var awakeID = UUID()
    @FocusState private var wallFocused: Bool

    private static let radius: CGFloat = 8
    /// 提示列文字佔用的高度
    private static let hintHeight: CGFloat = 76

    var body: some View {
        let cameras = store.cameras(source)
        let capacity = capacitySetting == 0 ? WallLayout.automatic(count: cameras.count) : capacitySetting
        let pages = WallLayout.pages(cameras, capacity: capacity)
        let current = min(page, max(pages.count - 1, 0))

        ZStack {
            Color.black
            wall(pages, current: current, capacity: capacity)
                .disabled(screen != .wall)
            switch screen {
            case .wall: EmptyView()
            case .camera(let ref):
                CameraView(ref: ref, siblings: cameras, autoReturn: autoReturn,
                           onSwitch: { screen = .camera($0) },
                           onLookback: { screen = .lookback(ref) },
                           onInput: { lastInput = Date() },
                           onClose: { close(ref, pages: pages) })
            case .lookback(let ref, let mark):
                LookbackView(ref: ref, bookmark: mark, onOpen: { screen = .lookback($0.camera, $0) }, onInput: { lastInput = Date() },
                             onIdleReturn: { if autoReturn > 0 { close(ref, pages: pages) } },
                             onClose: { screen = .camera(ref) })
                    .id(ref)   // 從書籤跳到另一支攝影機：重新開始
            }
            // 夜間調暗：操作時恢復原本亮度
            Color.black.opacity(dimming).allowsHitTesting(false)
        }
        .ignoresSafeArea()
        .animation(.easeInOut(duration: 0.3), value: awake)
        .animation(.easeInOut(duration: 1), value: dimming)
        .toolbarVisibility(.hidden, for: .navigationBar)
        .onAppear {
            store.lastWall = source
            wallFocused = true
        }
        .onDisappear { ScreenAwake.set(awakeID, false) }
        // 顯示監控牆時不進入螢幕保護程式
        .onChange(of: scenePhase, initial: true) { _, p in ScreenAwake.set(awakeID, p != .background) }
        .onChange(of: screen) { _, s in
            lastInput = Date()
            if s == .wall { wallFocused = true }
        }
        .task(id: lastInput) {
            awake = true
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { awake = false }
        }
        .task(id: PatrolKey(page: current, count: pages.count, seconds: patrolSeconds, lastInput: lastInput,
                            running: patrolling(pages.count))) {
            await patrol(current, count: pages.count, capacity: capacity)
        }
        .task {
            while !Task.isCancelled {
                now = Date()
                try? await Task.sleep(for: .seconds(60 - now.timeIntervalSince1970.truncatingRemainder(dividingBy: 60)))
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: ProcessInfo.thermalStateDidChangeNotification).receive(on: RunLoop.main)) { _ in
            hot = ProcessInfo.processInfo.thermalState.isHot
        }
    }

    // MARK: - 監控牆

    private func wall(_ pages: [[CameraRef]], current: Int, capacity: Int) -> some View {
        Button { press(pages, current) } label: {
            GeometryReader { geo in
                // 四周留一點邊，位移時不會切到畫面
                let inset = pixelShift ? Self.radius : 0
                let size = CGSize(width: geo.size.width - inset * 2, height: geo.size.height - inset * 2)
                ZStack {
                    ForEach(shownPages(current, count: pages.count), id: \.self) { p in
                        pageView(pages[p], capacity: capacity, size: size,
                                 highlight: p == current && awake && screen == .wall)
                            .opacity(p == current ? 1 : 0)
                    }
                    if pages.isEmpty { emptyState }
                }
                .frame(width: size.width, height: size.height)
                .overlay(alignment: .topTrailing) { problems }
                .overlay(alignment: .bottom) { if awake, screen == .wall { hints(pages, current) } }
                .offset(shift)
                .frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .buttonStyle(BareButtonStyle())
        .focusEffectDisabled()
        .focused($wallFocused)
        .onMoveCommand { move($0, pages, current, capacity) }
        .onPlayPauseCommand {
            wake()
            if pages.count > 1, patrolSeconds > 0 { patrolPaused.toggle() }
        }
    }

    private func shownPages(_ current: Int, count: Int) -> [Int] {
        guard count > 0 else { return [] }
        return [current] + (preloaded.map { $0 != current && $0 < count ? [$0] : [] } ?? [])
    }

    private func pageView(_ list: [CameraRef], capacity: Int, size: CGSize, highlight: Bool) -> some View {
        let cells = WallLayout.cells(capacity: capacity, count: list.count)
        let mixed = Set(store.cameras(source).map(\.deviceID)).count > 1
        return ZStack(alignment: .topLeading) {
            ForEach(Array(zip(list, cells).enumerated()), id: \.element.0) { i, item in
                let r = item.1
                let w = r.width * size.width, h = r.height * size.height
                if let d = store.device(item.0.deviceID) {
                    WallTile(device: d, channelID: item.0.channelID, width: w, active: streaming(item.0),
                             showsLabel: alwaysLabels || highlight, showsDevice: mixed,
                             labelInset: highlight ? max(0, r.maxY * size.height - (size.height - Self.hintHeight)) : 0, reduced: hot,
                             onLiveLimit: { liveLimited = true })
                        .padding(cells.count > 1 ? 2 : 0)
                        .overlay {
                            if highlight, i == min(selected, cells.count - 1), cells.count > 1 {
                                Rectangle().strokeBorder(.white, lineWidth: 6)
                            }
                        }
                        .frame(width: w, height: h)
                        .offset(x: r.minX * size.width, y: r.minY * size.height)
                }
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }

    /// 放大時監控牆在後面繼續播放，返回時每一格都有畫面；放大的那支由放大畫面接手，不重複連線。回看時全部停止
    private func streaming(_ ref: CameraRef) -> Bool {
        guard scenePhase != .background else { return false }
        return switch screen {
        case .wall: true
        case .camera(let r): r != ref
        case .lookback: false
        }
    }

    @ViewBuilder private var emptyState: some View {
        let devices = store.devices(in: source)
        VStack(spacing: 20) {
            if devices.contains(where: { $0.status == .connecting || $0.status == .disconnected }) {
                ProgressView()
                Text("連線中…")
            } else if devices.contains(where: { if case .error = $0.status { true } else { false } }) {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 60))
                Text("無法連線，會自動重試")
            } else {
                Image(systemName: "video.slash").font(.system(size: 60))
                Text("沒有攝影機")
            }
        }
        .font(.title3).foregroundStyle(.white.opacity(0.8))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 有問題的 DVR：一直顯示，直到恢復
    @ViewBuilder private var problems: some View {
        let list = store.devices(in: source).compactMap { d -> (id: UUID, text: String)? in
            guard case .error(let why) = d.status else { return nil }
            return (d.id, "\(d.config.name)：" + (d.needsPassword ? "尚未輸入密碼，請按返回鍵到「管理 DVR」輸入" : why))
        }
        if !list.isEmpty {
            VStack(alignment: .trailing, spacing: 8) {
                ForEach(list, id: \.id) { p in
                    Label(p.text, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 22, weight: .medium)).foregroundStyle(.yellow)
                        .lineLimit(2)
                        .padding(.horizontal, 18).padding(.vertical, 10)
                        .background(.black.opacity(0.7), in: .rect(cornerRadius: 14))
                }
            }
            .frame(maxWidth: 800, alignment: .trailing)
            .padding(24)
        }
    }

    private func hints(_ pages: [[CameraRef]], _ current: Int) -> some View {
        HStack(spacing: 36) {
            Text(store.title(source)).fontWeight(.semibold)
            if pages.count > 1 {
                Text("第 \(current + 1)／\(pages.count) 頁").monospacedDigit()
                if patrolSeconds > 0 {
                    Label(patrolPaused ? "輪播已暫停" : "每 \(patrolSeconds) 秒換頁", systemImage: patrolPaused ? "pause.fill" : "arrow.trianglehead.2.clockwise")
                }
            }
            Spacer()
            if !pages.isEmpty { Label("放大", systemImage: "button.programmable") }
            if pages.count > 1, patrolSeconds > 0 { Label(patrolPaused ? "繼續輪播" : "暫停輪播", systemImage: "playpause.fill") }
            Label("返回", systemImage: "chevron.backward")
            Text(now, format: .dateTime.hour().minute()).monospacedDigit()
        }
        .font(.system(size: 26)).foregroundStyle(.white)
        .padding(.horizontal, 60).padding(.top, 70).padding(.bottom, 30)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom))
        .transition(.opacity)
    }

    // MARK: - 操作

    /// 當下就標成已喚醒：等 `task(id: lastInput)` 才設的話，連按時後面幾下會被當成還沒喚醒而沒反應
    private func wake() {
        awake = true
        lastInput = Date()
    }

    private func press(_ pages: [[CameraRef]], _ current: Int) {
        let wasAwake = awake
        wake()
        guard pages.indices.contains(current) else { return }
        let list = pages[current]
        // 選取框收起來時先叫出來，免得放大到不知道是哪一支；只有一支就直接放大
        guard wasAwake || list.count == 1 else { return }
        screen = .camera(list[min(selected, list.count - 1)])
    }

    private func move(_ d: MoveCommandDirection, _ pages: [[CameraRef]], _ current: Int, _ capacity: Int) {
        let wasAwake = awake
        wake()
        guard wasAwake, pages.indices.contains(current) else { return }
        let cells = WallLayout.cells(capacity: capacity, count: pages[current].count)
        let i = min(selected, cells.count - 1)
        let direction: WallLayout.Direction = switch d {
        case .left: .left
        case .right: .right
        case .up: .up
        default: .down
        }
        if let n = WallLayout.neighbor(of: i, direction, in: cells) {
            selected = n
        } else if pages.count > 1, direction == .right {   // 走到邊緣再往外：換頁
            page = (current + 1) % pages.count
            selected = 0
        } else if pages.count > 1, direction == .left {
            page = (current - 1 + pages.count) % pages.count
            selected = pages[page].count - 1
        }
    }

    /// 從放大畫面回到監控牆：停在剛才看的那支攝影機
    private func close(_ ref: CameraRef, pages: [[CameraRef]]) {
        if let p = pages.firstIndex(where: { $0.contains(ref) }) {
            page = p
            selected = pages[p].firstIndex(of: ref) ?? 0
        }
        screen = .wall
    }

    // MARK: - 輪播

    private struct PatrolKey: Hashable {
        let page: Int, count: Int, seconds: Int
        let lastInput: Date
        let running: Bool
    }

    private func patrolling(_ count: Int) -> Bool {
        count > 1 && patrolSeconds > 0 && !patrolPaused && screen == .wall && scenePhase != .background
    }

    private func patrol(_ current: Int, count: Int, capacity: Int) async {
        preloaded = nil
        guard patrolling(count) else { return }
        // 換頁前幾秒先連好下一頁，換過去就有畫面。16 分割或 DVR 連線已達上限時不預先連，免得搶掉正在看的
        let lead = 4
        let next = (current + 1) % count
        try? await Task.sleep(for: .seconds(max(patrolSeconds - lead, 1)))
        guard !Task.isCancelled else { return }
        if capacity <= 9, !liveLimited { preloaded = next }
        try? await Task.sleep(for: .seconds(lead))
        guard !Task.isCancelled else { return }
        page = next
        selected = 0
    }

    // MARK: - 螢幕保護

    private var shift: CGSize {
        guard pixelShift else { return .zero }
        return ScreenCare.shift(step: Int(now.timeIntervalSince1970 / 60), radius: Self.radius)
    }

    private var dimming: Double {
        guard night != .off, !awake, ScreenCare.isNight(hour: Calendar.current.component(.hour, from: now), from: nightFrom, to: nightTo) else { return 0 }
        return night.opacity
    }
}

/// 不加任何對焦效果的按鈕（選取框自己畫）
struct BareButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}

extension ProcessInfo.ThermalState {
    var isHot: Bool { self == .serious || self == .critical }
}
