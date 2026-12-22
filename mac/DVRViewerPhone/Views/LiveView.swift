import DVRKit
import SwiftUI

/// 單一頻道即時影像。直放時影像在上、控制在下；橫放時影像全螢幕，點一下顯示／隱藏控制。
/// 影像下方空間足夠時（例如 iPhone Duo 外螢幕、一般 iPhone 直放），列出同一台 DVR 的其他頻道，點一下切換。
/// 從自訂畫面進來時，左右滑與清單改成那個畫面的攝影機，可能換到別台 DVR。
struct LiveView: View {
    /// 目前顯示的攝影機（可從下方清單切換）。不同 DVR 的頻道 ID 可能相同，換攝影機一律比對整個 `CameraRef`
    @State private var current: CameraRef
    private let initialDevice: DeviceModel
    @Environment(PhoneStore.self) private var store
    private var device: DeviceModel { store.device(current.deviceID) ?? initialDevice }
    private var channelID: String { current.channelID }
    @State private var size: CGSize = .zero

    /// 頻道切換時通知外層（分欄版面讓左側選取跟著移動）
    private let onChange: ((CameraRef) -> Void)?

    init(device: DeviceModel, channelID: String, onChange: ((CameraRef) -> Void)? = nil) {
        initialDevice = device
        self.onChange = onChange
        _current = State(initialValue: CameraRef(deviceID: device.id, channelID: channelID))
    }

    @State private var controller = LiveTileController()
    /// 進階功能開啟時，使用者選的畫質（預設高畫質）；未開啟一律高畫質
    @AppStorage("phone.live.mainStream") private var mainStream = true
    @AppStorage(PhoneSettings.advancedFeatures) private var advanced = false
    private var useMain: Bool { !advanced || mainStream }
    @AppStorage("phone.live.audio") private var audioOn = false
    @State private var showControls = true
    /// 旁白使用者沒辦法用「點一下畫面」叫出控制列：開啟旁白時一律顯示
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var showPTZ = false
    /// 橫向滿版時影像兩側有黑邊放按鈕
    @State private var sideSpace = true
    @State private var ptzError: String?
    /// 畫面在最上層（推入回放頁時停止即時串流）
    @State private var visible = false
    @Environment(\.verticalSizeClass) private var vSize
    @Environment(\.scenePhase) private var scenePhase
    /// 左右分欄（左側已列出所有攝影機）。從分割畫面推入的畫面拿不到外層設定的環境值，直接看寬度類別
    @Environment(\.horizontalSizeClass) private var hSize
    private var splitLayout: Bool { hSize == .regular }
    @Environment(\.phoneNav) private var nav
    @State private var awake = UUID()

    /// 影像全螢幕的版面：手機橫放，或按了「全畫面」
    private var landscape: Bool { vSize == .compact || fullScreen }
    private var fullScreen: Bool { nav?.fullScreen ?? false }
    /// 全畫面且寬高都充裕（iPhone Duo 展開內螢幕）：控制列放在影像下方，不蓋住畫面。
    /// 只看系統的寬高類別，不看量到的尺寸：尺寸在轉場途中會變，版面來回切換會讓影像圖層留在被移除的畫面上（黑畫面）
    private var controlsBelow: Bool { fullScreen && hSize == .regular && vSize != .compact }

    /// 手機橫向滿版：影像用滿高度，按鈕在兩側黑邊
    private var cinema: Bool { landscape && !controlsBelow }
    private var sideInset: CGFloat { splitLayout ? 16 : 0 }

    /// 影像（16:9）與控制列之外還剩約 160 pt 以上，才顯示頻道清單（分欄版面左側已有，不顯示）
    private var showChannelList: Bool {
        !splitLayout && !landscape && size.height - (size.width - sideInset * 2) * 9 / 16 - 80 > 160 && siblings.count > 1
    }

    /// 可以切換的攝影機：自訂畫面的攝影機，或同一台 DVR 的頻道
    private var siblings: [CameraRef] { store.siblings(of: current, nav: nav) }
    private var customView: CustomView? { store.customView(nav?.customID) }
    /// 自訂畫面混放多台 DVR 時，標出是哪一台
    private var dvrName: String? { Set(siblings.map(\.deviceID)).count > 1 ? device.config.name : nil }

    var body: some View {
        Group {
            if cinema {
                CinemaLayout(showButtons: showControls || voiceOver, showBar: false,
                             title: [dvrName, device.displayName(channelID)].compactMap(\.self).joined(separator: "・"), sideSpace: $sideSpace) {
                    withAnimation(.snappy) { showControls.toggle() }
                } video: { video(badgeInset: $0) } leadingTop: {
                    Button { leaveCinema() } label: {
                        CinemaButtonLabel(title: fullScreen ? "結束全畫面" : "返回",
                                          systemImage: fullScreen ? "arrow.down.right.and.arrow.up.left" : "chevron.left")
                    }
                } leadingBottom: {
                    if advanced {
                        Menu {
                            Picker("畫質", selection: $mainStream) {
                                Text("流暢").tag(false)
                                Text("高畫質").tag(true)
                            }
                        } label: { CinemaButtonLabel(title: "畫質", systemImage: "slider.horizontal.3") }
                    }
                } trailingTop: {
                    Button { nav?.pushKeepingFullScreen(.playback(current)) } label: {
                        CinemaButtonLabel(title: "錄影回放", systemImage: "clock.arrow.circlepath")
                    }
                    if device.ptzChannels.contains(channelID) {
                        Button { showPTZ.toggle() } label: {
                            CinemaButtonLabel(title: "雲台控制", systemImage: showPTZ ? "dpad.fill" : "dpad")
                        }
                    }
                } trailingBottom: {
                    Button { audioOn.toggle() } label: {
                        CinemaButtonLabel(title: audioOn ? "關閉聲音" : "開啟聲音",
                                          systemImage: audioOn ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    }
                    .disabled(controller.audioUnsupported)
                } bar: { EmptyView() }
                .buttonStyle(.plain)
                // 沒有黑邊、按鈕疊在影像上時：4 秒後收起（點一下畫面再出現）
                .task(id: [showControls, sideSpace, showPTZ]) {
                    guard showControls, !sideSpace, !showPTZ, !voiceOver else { return }
                    try? await Task.sleep(for: .seconds(4))
                    guard !Task.isCancelled else { return }
                    withAnimation(.snappy) { showControls = false }
                }
            } else if landscape {
                // 全畫面但影像下方有空間（iPhone Duo 展開）：控制列放影像下方
                // （黑底要延伸到安全區域外並和內容同一層：右側欄的「結束全畫面」按鈕在安全區域外，才收得到觸控）
                ZStack {
                    Color.black.ignoresSafeArea()
                    VStack(spacing: 0) {
                        video().frame(maxWidth: .infinity, maxHeight: .infinity)
                        if showControls || voiceOver {
                            controls
                                .padding(.horizontal)
                                .padding(.vertical, 10)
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
                .fullScreenSystemGestures()
            } else {
                VStack(spacing: 0) {
                    video()
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .background(.black)
                        .clipShape(.rect(cornerRadius: splitLayout ? 12 : 0))
                        .padding(.horizontal, sideInset)   // 手機直放：影像貼齊左右邊緣
                        .layoutPriority(1)   // 下方清單不可擠壓影像
                    controls.padding()
                    if showChannelList {
                        channelList
                    } else if UIDevice.current.userInterfaceIdiom == .pad && splitLayout {
                        OtherCameras(cameras: switchable, current: current, active: visible && scenePhase != .background) { current = $0 }
                            .padding(.horizontal, sideInset)
                            .padding(.bottom, 8)
                    } else {
                        Spacer()
                    }
                }
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .onChange(of: controlsBelow) { showControls = true }   // 全畫面時摺疊／展開：讓使用者看到按鈕在哪
        .navigationTitle(device.displayName(channelID))
        .navigationSubtitle(dvrName ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: audioOn, initial: true) { _, on in controller.setAudio(on) }
        .toolbar {
            if vSize != .compact {   // 手機橫放本來就是全畫面
                ToolbarItem(placement: .topBarTrailing) {
                    Button { enterFullScreen() } label: {
                        Label("全畫面", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                }
            }
            if device.ptzChannels.contains(channelID) {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showPTZ.toggle() } label: { Label("雲台控制", systemImage: showPTZ ? "dpad.fill" : "dpad") }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: PhoneRoute.playback(current)) {
                    Label("錄影回放", systemImage: "clock.arrow.circlepath")
                }
            }
        }
        .task(id: StreamKey(channelID: channelID, main: useMain, conn: ObjectIdentifier(device.connection),
                            ready: device.webStreaming != nil, visible: visible && scenePhase != .background)) {
            guard visible, scenePhase != .background, device.webStreaming != nil else { return }  // 等待偵測完成（WebSocket 或私有協定）
            // 串流向保留區借用：畫面因摺疊／展開被重建時直接接手，不必重新連線
            await LiveStreamPool.shared.borrow(connection: device.connection, channelID: channelID,
                                               mainStream: useMain) { c in
                controller = c
                c.setAudio(audioOn)
            }
        }
        .reportsEmptyChannel(controller, device: device, channelID: channelID)
        // 雲台面板：半高工作表，影像仍在上方可見
        .sheet(isPresented: $showPTZ) {
            PTZPad(connection: device.connection, channelID: channelID, onError: { ptzError = $0 }, glassBackground: false)
                .presentationDetents([.height(420)])
                .presentationBackgroundInteraction(.enabled)
                .presentationDragIndicator(.visible)
        }
        .onChange(of: current, initial: true) { old, ref in
            nav?.liveChannel = ref   // 摺疊／展開時停在同一支攝影機
            guard old != ref else { return }
            showPTZ = false
            onChange?(ref)
        }
        .alert("雲台", isPresented: Binding(get: { ptzError != nil }, set: { if !$0 { ptzError = nil } })) {
            Button("好") { ptzError = nil }
        } message: { Text(ptzError ?? "") }
        .onAppear {
            visible = true
            ScreenAwake.set(awake, true)   // 看影像時不自動鎖定
            // 摺疊／展開後畫面被重建：沿用左右滑換過的攝影機
            if nav?.justChangedLayout == true, let c = nav?.liveChannel, nav?.follows(c, from: current) == true, c != current {
                current = c
            }
        }
        .onDisappear { visible = false; ScreenAwake.set(awake, false) }
    }

    /// 手機直放：轉成橫向滿版；分欄（iPhone Duo 展開）：留在原方向，只收起其他介面
    private func enterFullScreen() {
        showControls = true
        withAnimation(.snappy) { nav?.fullScreen = true }
        PhoneOrientation.lockLandscape()   // iPad 與展開的 Duo 不會真的鎖
    }

    private func leaveCinema() {
        if fullScreen { withAnimation(.snappy) { nav?.fullScreen = false } } else { nav?.goBack() }
    }

    private func video(badgeInset: CGFloat = 0) -> some View {
        ZStack {
            ZoomableVideo(renderer: controller.renderer, onSwipe: { switchChannel(by: $0) }, badgeInset: badgeInset)
                .id(current)   // 切換頻道時還原縮放
            overlay
        }
    }

    @ViewBuilder private var overlay: some View {
        if device.webStreaming == nil {
            status("偵測影像傳輸方式…", spinning: true)
        } else {
            switch controller.phase {
            case .idle, .connecting: status("連線中…", spinning: true)
            case .reconnecting(let why): status("重新連線：\(why)", spinning: true)
            case .undecodable(let why): status(why, spinning: false)
            case .playing: EmptyView()
            }
        }
    }

    private func status(_ text: String, spinning: Bool) -> some View {
        VStack(spacing: 8) {
            if spinning { ProgressView().tint(.white) }
            Text(text).font(.footnote).foregroundStyle(.white.opacity(0.85)).multilineTextAlignment(.center)
        }
        .padding()
    }

    private var controls: some View {
        HStack(spacing: 16) {
            if advanced {
                Picker("畫質", selection: $mainStream) {
                    Text("流暢").tag(false)
                    Text("高畫質").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 200)
            }

            Spacer()

            if let t = controller.lastFrameTime {
                Text(t, format: .dateTime.hour().minute().second())
                    .environment(\.timeZone, device.timeZone.timeZone(for: t))   // 與畫面上 DVR 的時間一致
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Button {
                audioOn.toggle()
            } label: {
                Image(systemName: audioOn ? "speaker.wave.2.fill" : "speaker.slash.fill")
                    .frame(width: 32, height: 32)   // 加上按鈕外框後約 44 點（最小點按範圍）
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.circle)
            .disabled(controller.audioUnsupported)
            .accessibilityLabel(audioOn ? "關閉聲音" : "開啟聲音")
        }
    }

    /// 同一台 DVR 的頻道，或自訂畫面的攝影機（只顯示名稱，不播影像，不額外佔用頻寬與連線）
    private var channelList: some View {
        List {
            Section {
                ForEach(siblings, id: \.self) { ref in
                    let dev = store.device(ref.deviceID)
                    let on = dev?.isOnline(ref.channelID) == true
                    let current = ref == self.current
                    Button {
                        if !current { self.current = ref }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: current ? "play.circle.fill" : (on ? "video" : "video.slash"))
                                .foregroundStyle(current ? Color.accentColor : .secondary)
                                .frame(width: 24)
                            Text(dev?.displayName(ref.channelID) ?? "頻道")
                                .foregroundStyle(current ? Color.accentColor : (on ? .primary : .secondary))
                                .fontWeight(current ? .semibold : .regular)
                            Spacer()
                            Text(on ? detail(ref) : "離線").font(.caption).foregroundStyle(.secondary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(!on)
                    .listRowBackground(current ? Color.accentColor.opacity(0.12) : nil)
                }
            } header: {
                Text(customView.map { "\($0.name)・切換攝影機" } ?? "\(device.config.name)・切換頻道")
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.top, 0, for: .scrollContent)
    }

    /// 清單右側：自訂畫面顯示是哪台 DVR，否則顯示頻道編號
    private func detail(_ ref: CameraRef) -> String {
        guard let dev = store.device(ref.deviceID) else { return "" }
        if customView != nil { return dev.config.name }
        return dev.channels.first { $0.id == ref.channelID }.map { "頻道 \($0.index + 1)" } ?? ""
    }

    /// 在線上、可以切換過去的攝影機。DVR 的空頻道略過；自訂畫面是使用者自己選的，不略過
    private var switchable: [CameraRef] {
        let custom = customView != nil
        return siblings.filter { r in
            guard let d = store.device(r.deviceID), d.isOnline(r.channelID) else { return false }
            return custom || r == current || !d.isEmpty(r.channelID)
        }
    }

    /// 左右滑切換：在線上的攝影機之間循環（依自訂排序）
    private func switchChannel(by step: Int) {
        let list = switchable
        guard !list.isEmpty, list != [current] else { return }
        guard let i = list.firstIndex(of: current) else { current = list[0]; return }   // 目前這支離線
        current = list[(i + step + list.count) % list.count]
    }

    private struct StreamKey: Hashable {
        let channelID: String
        let main: Bool
        let conn: ObjectIdentifier
        let ready: Bool
        let visible: Bool
    }
}
