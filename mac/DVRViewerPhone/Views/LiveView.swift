import DVRKit
import SwiftUI

/// 單一頻道即時影像。直放時影像在上、控制在下；橫放時影像全螢幕，點一下顯示／隱藏控制。
/// 影像下方空間足夠時（例如 iPhone Duo 外螢幕、一般 iPhone 直放），列出同一台 DVR 的其他頻道，點一下切換。
struct LiveView: View {
    let device: DeviceModel

    /// 目前顯示的頻道（可從下方清單切換）
    @State private var channelID: String
    @State private var size: CGSize = .zero

    /// 頻道切換時通知外層（分欄版面讓左側選取跟著移動）
    private let onChannelChange: ((String) -> Void)?

    init(device: DeviceModel, channelID: String, onChannelChange: ((String) -> Void)? = nil) {
        self.device = device
        self.onChannelChange = onChannelChange
        _channelID = State(initialValue: channelID)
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
    @State private var ptzError: String?
    /// 畫面在最上層（推入回放頁時停止即時串流）
    @State private var visible = false
    @Environment(\.verticalSizeClass) private var vSize
    @Environment(\.scenePhase) private var scenePhase
    /// 左右分欄（左側已列出所有攝影機）。從分割畫面推入的畫面拿不到外層設定的環境值，直接看寬度類別
    @Environment(\.horizontalSizeClass) private var hSize
    private var splitLayout: Bool { hSize == .regular }
    @Environment(\.phoneNav) private var nav

    /// 影像全螢幕的版面：手機橫放，或按了「全畫面」
    private var landscape: Bool { vSize == .compact || fullScreen }
    private var fullScreen: Bool { nav?.fullScreen ?? false }
    /// 全畫面（導覽列已隱藏）且影像（16:9）下方還有約 120 pt：控制列放在影像下方，不蓋住畫面（例如 iPhone Duo 展開內螢幕）
    private var controlsBelow: Bool { fullScreen && size.height - size.width * 9 / 16 >= 120 }

    /// 影像（16:9）與控制列之外還剩約 160 pt 以上，才顯示頻道清單（分欄版面左側已有，不顯示）
    private var showChannelList: Bool {
        !splitLayout && !landscape && size.height - (size.width - 32) * 9 / 16 - 80 > 160 && device.channels.count > 1
    }

    var body: some View {
        Group {
            if landscape {
                ZStack {
                    Color.black.ignoresSafeArea()
                    VStack(spacing: 0) {
                        video.frame(maxWidth: .infinity, maxHeight: .infinity)
                        if controlsBelow && (showControls || voiceOver) {
                            controls
                                .padding(.horizontal)
                                .padding(.vertical, 10)
                                .environment(\.colorScheme, .dark)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                    // 玻璃控制列用「浮現」轉場（淡入淡出會留下霧濛濛的殘影）
                    GlassEffectContainer {
                        if !controlsBelow && (showControls || voiceOver) {
                            VStack {
                                Spacer()
                                controls
                                    .padding(12)
                                    .glassEffect(in: .rect(cornerRadius: 20))
                                    .glassEffectTransition(.materialize)
                                    .padding()
                            }
                        }
                    }
                }
                .contentShape(.rect)
                .onTapGesture { withAnimation { showControls.toggle() } }
                // 按「全畫面」時導覽列一律隱藏（右上角有結束按鈕），影像與控制列才能用到整個高度；手機橫放照舊點一下顯示
                .toolbarVisibility(!fullScreen && (showControls || voiceOver) ? .visible : .hidden, for: .navigationBar)
                .statusBarHidden(fullScreen || !(showControls || voiceOver))
                .fullScreenExitButton(visible: fullScreen && (showControls || voiceOver)) {
                    withAnimation(.snappy) { nav?.fullScreen = false }
                }
                .persistentSystemOverlays(.hidden)
            } else {
                VStack(spacing: 0) {
                    video
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .background(.black)
                        .clipShape(.rect(cornerRadius: 12))
                        .padding(.horizontal)
                        .layoutPriority(1)   // 下方清單不可擠壓影像
                    controls.padding()
                    if showChannelList {
                        channelList
                    } else {
                        Spacer()
                    }
                }
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .navigationTitle(device.displayName(channelID))
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: audioOn, initial: true) { _, on in controller.setAudio(on) }
        .toolbar {
            if vSize != .compact {   // 手機橫放本來就是全畫面
                ToolbarItem(placement: .topBarTrailing) {
                    Button { withAnimation(.snappy) { nav?.fullScreen.toggle(); showControls = true } } label: {
                        Label(fullScreen ? "結束全畫面" : "全畫面",
                              systemImage: fullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                    }
                }
            }
            if device.ptzChannels.contains(channelID) {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showPTZ.toggle() } label: { Label("雲台控制", systemImage: showPTZ ? "dpad.fill" : "dpad") }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: PhoneRoute.playback(CameraRef(deviceID: device.id, channelID: channelID))) {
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
        .onChange(of: channelID, initial: true) { old, id in
            nav?.liveChannel = CameraRef(deviceID: device.id, channelID: id)   // 摺疊／展開時停在同一支攝影機
            guard old != id else { return }
            showPTZ = false
            onChannelChange?(id)
        }
        .alert("雲台", isPresented: Binding(get: { ptzError != nil }, set: { if !$0 { ptzError = nil } })) {
            Button("好") { ptzError = nil }
        } message: { Text(ptzError ?? "") }
        .onAppear {
            visible = true
            UIApplication.shared.isIdleTimerDisabled = true   // 看影像時不自動鎖定
            // 摺疊／展開後畫面被重建：沿用左右滑換過的攝影機
            if nav?.justChangedLayout == true, let c = nav?.liveChannel, c.deviceID == device.id, c.channelID != channelID {
                channelID = c.channelID
            }
        }
        .onDisappear { visible = false; UIApplication.shared.isIdleTimerDisabled = false }
    }

    private var video: some View {
        ZStack {
            ZoomableVideo(renderer: controller.renderer, onSwipe: { switchChannel(by: $0) })
                .id(channelID)   // 切換頻道時還原縮放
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

    /// 同一台 DVR 的頻道（只顯示名稱，不播影像，不額外佔用頻寬與連線）
    private var channelList: some View {
        List {
            Section {
                ForEach(device.orderedChannels, id: \.id) { ch in
                    let on = device.isOnline(ch.id)
                    let current = ch.id == channelID
                    Button {
                        if !current { channelID = ch.id }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: current ? "play.circle.fill" : (on ? "video" : "video.slash"))
                                .foregroundStyle(current ? Color.accentColor : .secondary)
                                .frame(width: 24)
                            Text(device.displayName(ch.id))
                                .foregroundStyle(current ? Color.accentColor : (on ? .primary : .secondary))
                                .fontWeight(current ? .semibold : .regular)
                            Spacer()
                            Text(on ? "頻道 \(ch.index + 1)" : "離線").font(.caption).foregroundStyle(.secondary)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(!on)
                    .listRowBackground(current ? Color.accentColor.opacity(0.12) : nil)
                }
            } header: {
                Text("\(device.config.name)・切換頻道")
            }
        }
        .listStyle(.insetGrouped)
        .contentMargins(.top, 0, for: .scrollContent)
    }

    /// 左右滑切換：在線上的頻道之間循環（依自訂排序，略過空頻道）
    private func switchChannel(by step: Int) {
        let list = device.orderedChannels.filter { device.isOnline($0.id) && (!device.isEmpty($0.id) || $0.id == channelID) }.map(\.id)
        guard list.count > 1 else { return }
        let i = list.firstIndex(of: channelID) ?? 0
        channelID = list[(i + step + list.count) % list.count]
    }

    private struct StreamKey: Hashable {
        let channelID: String
        let main: Bool
        let conn: ObjectIdentifier
        let ready: Bool
        let visible: Bool
    }
}
