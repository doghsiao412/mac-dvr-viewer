import SwiftUI

/// 單一攝影機畫面：串流、狀態、名稱、截圖、數位縮放
struct VideoTile: View {
    @Environment(AppStore.self) private var store
    let ref: CameraRef
    let device: DeviceModel
    var mainStream: Bool
    var aspect: VideoAspect
    /// 這一格是即時畫面中選取的格子（選單列的截圖、雲台指令對它執行）
    var isSelected = false
    /// 呼叫端加在右鍵選單後段的項目
    var extraMenu: AnyView?

    /// 顯示中的串流（向 `LiveStreamPool` 借用）
    @State private var controller = LiveTileController()
    /// 同一支攝影機換碼流（放大／縮回）時，新串流出畫面前先繼續顯示原本的
    @State private var pending: LiveTileController?
    @State private var shownKey: StreamKey?
    /// 放大時暫時借來顯示的子碼流（主碼流出畫面後放開）
    @State private var preview: LiveStreamPool.Lease?
    @State private var zoom: CGFloat = 1
    @State private var baseZoom: CGFloat = 1
    @State private var pan: CGSize = .zero
    @State private var basePan: CGSize = .zero
    @State private var hovering = false
    @State private var showPTZ = false
    @State private var tileWidth: CGFloat = 0

    private struct StreamKey: Hashable {
        let ref: CameraRef
        let main: Bool
        let conn: ObjectIdentifier
        let ready: Bool
    }

    var body: some View {
        GeometryReader { geo in
            VideoSurface(renderer: controller.renderer, aspect: aspect)
                .scaleEffect(zoom)
                .offset(pan)
                .frame(width: geo.size.width, height: geo.size.height)
                .clipped()
                .gesture(magnify)
                // 放大後才能拖曳平移；沒放大時留給自訂畫面拖曳格子換位置（否則會被這個手勢攔下）
                .simultaneousGesture(drag(geo.size), isEnabled: zoom > 1.01)
        }
        .background(Color.black)
        .overlay(alignment: .center) { statusOverlay }
        .overlay(alignment: .bottomLeading) { nameBar }
        .overlay(alignment: .topTrailing) { if hovering { tileButtons } }
        .overlay(alignment: .bottomTrailing) {
            // 玻璃面板用「浮現」轉場出現與消失（淡入淡出會留下霧濛濛的殘影）
            GlassEffectContainer {
                if showPTZ && canPTZ {
                    PTZPad(connection: device.connection, channelID: ref.channelID) { store.showToast($0) }
                        .padding(10)
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { tileWidth = $0 }
        .reportsEmptyChannel(controller, device: device, channelID: ref.channelID)
        .animation(.snappy(duration: 0.2), value: showPTZ)
        .onHover { hovering = $0 }
        // 滑鼠移上去才出現的按鈕，也放進右鍵選單（鍵盤與旁白可用）
        .contextMenu {
            Button(audioOn ? "關閉聲音" : "開啟聲音") { toggleAudio() }
            Button("截圖") { takeSnapshot() }
            Button("重新整理") { (pending ?? controller).reload() }
            if canPTZ { Button(showPTZ ? "隱藏雲台控制" : "雲台控制") { showPTZ.toggle() } }
            if zoom > 1.01 { Button("重設縮放") { resetZoom() } }
            if let extraMenu {
                Divider()
                extraMenu
            }
        }
        .onChange(of: store.tileCommand?.id) { _, _ in
            guard isSelected, let c = store.tileCommand else { return }
            switch c.kind {
            case .snapshot: takeSnapshot()
            case .togglePTZ:
                if canPTZ { showPTZ.toggle() } else { store.showToast("放大畫面後才能使用雲台控制") }
            }
        }
        .onChange(of: audioOn, initial: true) { _, on in controller.setAudio(on) }
        .onChange(of: store.volume, initial: true) { _, v in controller.setVolume(v) }
        .onAppear {
            #if DEBUG
            if UITestHarness.scene == "ptz" { showPTZ = true }
            #endif
        }
        .onChange(of: pending?.phase) { _, p in
            if p == .playing, let n = pending { pending = nil; promote(n) }
        }
        .task(id: StreamKey(ref: ref, main: mainStream, conn: ObjectIdentifier(device.connection), ready: device.webStreaming != nil)) {
            guard device.webStreaming != nil else { return }  // 等待偵測完成（WebSocket 或私有協定）
            #if DEBUG
            if !UITestHarness.streams { return }   // 版面測試：不開影像串流
            #endif
            // 串流向保留區借用：縮回分割畫面、換頁回來、換格子時直接接手，不必重新等畫面
            let key = StreamKey(ref: ref, main: mainStream, conn: ObjectIdentifier(device.connection), ready: true)
            var mine: LiveTileController?
            // 剛放大成單一畫面（新的格子、還沒有畫面）：先借這支攝影機剛放開的子碼流顯示，主碼流出畫面再換過去
            if controller.phase != .playing, preview == nil {
                // 新的格子：稍等舊畫面先把串流還回保留區（同一次畫面更新裡，新格子的 task 可能比舊格子取消得早），
                // 才接得到原本的串流
                try? await Task.sleep(for: .milliseconds(80))
                guard !Task.isCancelled else { return }
            }
            if mainStream, controller.phase != .playing, preview == nil, !Task.isCancelled,
               let (lease, c) = LiveStreamPool.shared.acquireIdle(connection: device.connection, channelID: ref.channelID, mainStream: false) {
                preview = lease
                shownKey = StreamKey(ref: ref, main: false, conn: key.conn, ready: true)
                promote(c)
            }
            await LiveStreamPool.shared.borrow(connection: device.connection, channelID: ref.channelID,
                                               mainStream: mainStream) { c in
                mine = c
                show(c, key: key)
            }
            if let mine, pending === mine { pending = nil }
            releasePreview()
        }
    }

    /// 換上新借到的串流。同一支攝影機只是換碼流、新串流還沒出畫面時，先留著原本的畫面
    private func show(_ c: LiveTileController, key: StreamKey) {
        c.onLiveLimit = { [device] in store.noteLiveLimit(device.id) }
        c.onAudioUnsupported = { [ref] in
            if store.audioRef == ref { store.audioRef = nil }
            store.showToast("此頻道沒有聲音")
        }
        let sameCamera = shownKey?.ref == key.ref && shownKey?.conn == key.conn
        shownKey = key
        if sameCamera, controller !== c, controller.phase == .playing, c.phase != .playing {
            c.setAudio(false)
            pending = c
        } else {
            pending = nil
            promote(c)
        }
    }

    private func promote(_ c: LiveTileController) {
        if controller !== c { controller.setAudio(false) }
        let wasPreview = preview != nil && controller !== c && shownKey?.main == true
        controller = c
        c.setAudio(audioOn)
        c.setVolume(store.volume)
        if wasPreview { releasePreview() }
    }

    private func releasePreview() {
        if let p = preview { preview = nil; LiveStreamPool.shared.release(p) }
    }

    // MARK: - 疊加資訊

    @ViewBuilder private var statusOverlay: some View {
        if !device.isOnline(ref.channelID) && device.status == .online {
            badge("頻道離線", "video.slash")
        } else {
            switch controller.phase {
            case .connecting, .idle:
                ProgressView().controlSize(.small).padding(10).videoStatusBackground(Circle())
            case .reconnecting(let why):
                VStack(spacing: 4) {
                    ProgressView().controlSize(.small)
                    Text("重新連線中").font(.caption)
                    Text(why).font(.caption2).lineLimit(2).multilineTextAlignment(.center)
                }
                .padding(10)
                .videoStatusBackground(RoundedRectangle(cornerRadius: 14))
            case .undecodable(let why):
                VStack(spacing: 4) {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                    Text("無法顯示畫面").font(.caption)
                    Text(why).font(.caption2).lineLimit(3).multilineTextAlignment(.center)
                }
                .padding(10)
                .frame(maxWidth: 260)
                .videoStatusBackground(RoundedRectangle(cornerRadius: 14))
            case .playing:
                EmptyView()
            }
        }
    }

    private func badge(_ text: String, _ symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.caption)
            .padding(.horizontal, 10).padding(.vertical, 5)
            .videoStatusBackground(Capsule())
    }

    private var nameBar: some View {
        HStack(spacing: 6) {
            Text(device.displayName(ref.channelID)).fontWeight(.medium)
            if audioOn { Image(systemName: "speaker.wave.2.fill").foregroundStyle(.yellow) }
            if controller.mainStreamLimited {
                // 主串流暫時沒有資料，這格先顯示子串流；恢復後會自動換回，標示也會消失
                Text("子").font(.caption2.weight(.semibold)).foregroundStyle(.orange)
                    .accessibilityLabel("暫時使用子串流")
            } else if mainStream && store.advancedFeatures {
                Text("主").font(.caption2.weight(.semibold)).foregroundStyle(.tint)
            }
            if let t = controller.lastFrameTime {
                Text(t, format: .dateTime.hour().minute().second()).monospacedDigit().foregroundStyle(.white.opacity(0.85))
                    .environment(\.timeZone, device.timeZone.timeZone(for: t))   // 與畫面上 DVR 的時間一致
            }
            if zoom > 1.01 { Text(String(format: "%.1f×", zoom)).foregroundStyle(.yellow) }
        }
        .font(.caption)
        .videoLabelStyle()
        .padding(6)
        .allowsHitTesting(false)
    }

    private var tileButtons: some View {
        GlassEffectContainer(spacing: 6) {
        HStack(spacing: 6) {
            if zoom > 1.01 {
                iconButton("arrow.down.right.and.arrow.up.left", "重設縮放") { resetZoom() }
            }
            iconButton(audioOn ? "speaker.wave.2.fill" : "speaker.slash", audioOn ? "關閉聲音" : "開啟聲音（同時只有一個畫面出聲）") {
                toggleAudio()
            }
            if canPTZ {
                iconButton(showPTZ ? "dpad.fill" : "dpad", showPTZ ? "隱藏雲台控制" : "雲台控制") { showPTZ.toggle() }
            }
            iconButton("camera", "截圖") { takeSnapshot() }
        }
        }
        .padding(6)
    }

    private var audioOn: Bool { store.audioRef == ref }

    private func takeSnapshot() {
        store.saveSnapshot(controller.renderer.lastPixelBuffer, name: device.displayName(ref.channelID),
                           time: controller.renderer.lastTime,
                           timeZone: device.timeZone.timeZone(for: controller.renderer.lastTime ?? Date()))
    }

    /// 支援雲台、且畫面夠大（放大或單一畫面）時才提供雲台控制
    private var canPTZ: Bool { device.ptzChannels.contains(ref.channelID) && tileWidth >= 480 }

    private func toggleAudio() {
        if audioOn { store.audioRef = nil; return }
        store.audioRef = ref
    }

    private func iconButton(_ symbol: String, _ help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.caption)
                .frame(width: 18, height: 18)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .controlSize(.small)
        .help(help)
        .accessibilityLabel(help)
    }

    // MARK: - 數位縮放（觸控板捏合；放大後可拖曳平移）

    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged { v in zoom = min(max(baseZoom * v.magnification, 1), 8) }
            .onEnded { _ in
                baseZoom = zoom
                if zoom <= 1.01 { resetZoom() }
            }
    }

    private func drag(_ size: CGSize) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { v in
                guard zoom > 1.01 else { return }
                let maxX = size.width * (zoom - 1) / 2, maxY = size.height * (zoom - 1) / 2
                pan = CGSize(width: min(max(basePan.width + v.translation.width, -maxX), maxX),
                             height: min(max(basePan.height + v.translation.height, -maxY), maxY))
            }
            .onEnded { _ in basePan = pan }
    }

    private func resetZoom() {
        withAnimation(.snappy) { zoom = 1; baseZoom = 1; pan = .zero; basePan = .zero }
    }
}

/// 獨立攝影機視窗：可移到第二螢幕、可設為置頂
struct CameraWindowView: View {
    @Environment(AppStore.self) private var store
    let ref: CameraRef
    @State private var floating = false
    /// 進階功能才能改用子串流；預設主串流（高畫質）
    @State private var mainStream = true

    var body: some View {
        Group {
            if let dev = store.device(ref.deviceID) {
                VideoTile(ref: ref, device: dev, mainStream: !store.advancedFeatures || mainStream,
                          aspect: store.cameraAspect[ref] ?? .fit)
                    .navigationTitle(dev.displayName(ref.channelID))
            } else {
                ContentUnavailableView("找不到設備", systemImage: "video.slash")
            }
        }
        .background(WindowLevelSetter(floating: floating))
        .toolbar {
            ToolbarItemGroup {
                if store.advancedFeatures {
                    Picker("串流", selection: $mainStream) {
                        Text("子串流").tag(false)
                        Text("主串流").tag(true)
                    }
                    .pickerStyle(.segmented)
                }
                Picker("比例", selection: Binding(get: { store.cameraAspect[ref] ?? .fit },
                                                set: { store.cameraAspect[ref] = $0 })) {
                    ForEach(VideoAspect.allCases) { Text($0.title).tag($0) }
                }
                Toggle(isOn: $floating) { Label("置頂", systemImage: floating ? "pin.fill" : "pin") }
                    .help("讓此視窗保持在最上層")
            }
        }
    }
}

/// 設定所在 NSWindow 的層級（置頂小視窗）
struct WindowLevelSetter: NSViewRepresentable {
    var floating: Bool
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ v: NSView, context: Context) {
        DispatchQueue.main.async {
            v.window?.level = floating ? .floating : .normal
            v.window?.collectionBehavior.insert(.fullScreenAuxiliary)
        }
    }
}
