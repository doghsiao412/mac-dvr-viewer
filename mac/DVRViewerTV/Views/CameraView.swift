import DVRKit
import SwiftUI

/// 放大單一攝影機（高畫質）。控制列收起時左右鍵直接換攝影機；按一下或上下鍵叫出控制列。
struct CameraView: View {
    let ref: CameraRef
    let siblings: [CameraRef]
    let autoReturn: Int
    var onSwitch: (CameraRef) -> Void
    var onLookback: () -> Void
    var onInput: () -> Void
    var onClose: () -> Void

    private enum Item: Hashable { case stage, lookback, sound, previous, next }

    @Environment(TVStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(TVSettings.sound) private var sound = false
    @AppStorage(TVSettings.aspect) private var aspect = VideoAspect.fit
    @State private var controller = LiveTileController()
    /// 還沒接到串流（約 0.1 秒）：先讓後面的監控牆透出來，不要閃一下黑畫面
    @State private var attached = false
    /// 主串流出畫面之前，先接手監控牆剛放開的子串流，不會黑一下
    @State private var placeholder: LiveTileController?
    @State private var lostSince: Date?
    @State private var controls = false
    @State private var lastInput = Date()
    @State private var showsName = true
    @FocusState private var focus: Item?

    private var device: DeviceModel? { store.device(ref.deviceID) }

    var body: some View {
        ZStack {
            Color.black.opacity(attached ? 1 : 0)
            if let p = placeholder {
                VideoSurface(renderer: p.renderer, aspect: aspect).opacity(lostSince == nil ? 1 : 0.35)
            }
            VideoSurface(renderer: controller.renderer, aspect: aspect)
                .opacity(placeholder != nil || !attached ? 0 : lostSince == nil ? 1 : 0.35)
            status
            Button { input(); show() } label: { Color.clear.contentShape(.rect) }
                .buttonStyle(BareButtonStyle())
                .focusEffectDisabled()
                .focused($focus, equals: .stage)
                .disabled(controls)
                .onMoveCommand { d in
                    input()
                    switch d {
                    case .left: step(-1)
                    case .right: step(1)
                    default: show()
                    }
                }
                .accessibilityLabel("\(name)，按一下顯示控制")
            if showsName || controls {
                Text(name)
                    .font(.system(size: 32, weight: .semibold)).videoLabelStyle()
                    .padding(50)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .transition(.opacity)
            }
            if controls { controlBar }
        }
        .animation(.easeInOut(duration: 0.25), value: controls)
        .animation(.easeInOut(duration: 0.25), value: showsName)
        .onAppear { focus = .stage }
        .onExitCommand { input(); controls ? hide() : onClose() }
        .onPlayPauseCommand { input(); sound.toggle() }
        .onChange(of: focus) { _, f in if f != .stage { input() } }
        .onChange(of: sound) { _, on in controller.setAudio(on) }
        .tracksLostSignal(ref, controller: controller, watching: ready, since: $lostSince)
        .task(id: lastInput) {
            showsName = true
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled else { return }
            showsName = false
            if controls { hide() }
            // 有人放大後離開：自動回到監控牆
            guard autoReturn > 0, siblings.count > 1 else { return }
            try? await Task.sleep(for: .seconds(autoReturn * 60 - 6))
            if !Task.isCancelled { onClose() }
        }
        .task(id: StreamKey(ref: ref, connection: device.map { ObjectIdentifier($0.connection) }, ready: ready)) { await stream() }
    }

    private var name: String {
        guard let device else { return "" }
        let n = device.displayName(ref.channelID)
        return Set(siblings.map(\.deviceID)).count > 1 ? "\(device.config.name)・\(n)" : n
    }

    // MARK: - 串流

    private struct StreamKey: Hashable { let ref: CameraRef; let connection: ObjectIdentifier?; let ready: Bool }

    private var ready: Bool { scenePhase != .background && device?.webStreaming != nil && device?.isOnline(ref.channelID) == true }

    private func stream() async {
        guard ready, let device else { attached = true; return }
        let pool = LiveStreamPool.shared
        try? await Task.sleep(for: .milliseconds(60))   // 等監控牆放開這支攝影機的串流
        guard !Task.isCancelled else { return }
        let (lease, main) = pool.acquire(connection: device.connection, channelID: ref.channelID, mainStream: true)
        var spare: LiveStreamPool.Lease?
        lostSince = nil
        controller = main
        main.setVolume(1)   // 音量由電視遙控器控制
        main.setAudio(sound)
        if main.phase != .playing, let (l, c) = pool.acquireIdle(connection: device.connection, channelID: ref.channelID, mainStream: false) {
            spare = l
            placeholder = c
        }
        attached = true
        while !Task.isCancelled {
            if let l = spare, main.phase == .playing {
                placeholder = nil
                pool.release(l)
                spare = nil
            }
            try? await Task.sleep(for: spare == nil ? .seconds(3600) : .milliseconds(100))
        }
        placeholder = nil
        if let l = spare { pool.release(l) }
        pool.release(lease)
    }

    @ViewBuilder private var status: some View {
        if let device, !device.isOnline(ref.channelID) {
            note("離線", "video.slash")
        } else if let t = lostSince {
            VStack(spacing: 10) {
                Label("訊號中斷，重新連線中", systemImage: "wifi.exclamationmark").foregroundStyle(.yellow)
                Text(t, style: .timer).monospacedDigit()
            }
            .font(.title3).padding(30).background(.black.opacity(0.6), in: .rect(cornerRadius: 24))
        } else {
            switch controller.phase {
            case .playing: EmptyView()
            case .undecodable(let why): note(why, "exclamationmark.triangle.fill")
            case .reconnecting(let why): note(why, "exclamationmark.triangle")
            default: if attached, placeholder == nil { ProgressView() }
            }
        }
    }

    private func note(_ text: String, _ symbol: String) -> some View {
        Label(text, systemImage: symbol).font(.title3).foregroundStyle(.white)
            .padding(30).background(.black.opacity(0.6), in: .rect(cornerRadius: 24)).frame(maxWidth: 1200)
    }

    // MARK: - 控制列

    private var controlBar: some View {
        VStack(spacing: 22) {
            Spacer()
            HStack(spacing: 30) {
                Button { input(); step(-1) } label: { Label("上一支", systemImage: "chevron.left") }
                    .focused($focus, equals: .previous).disabled(siblings.count < 2)
                Button { onLookback() } label: { Label("回看", systemImage: "clock.arrow.circlepath") }
                    .focused($focus, equals: .lookback)
                Button { input(); sound.toggle() } label: {
                    Label(controller.audioUnsupported && sound ? "沒有聲音" : sound ? "關閉聲音" : "開啟聲音",
                          systemImage: sound && !controller.audioUnsupported ? "speaker.wave.2.fill" : "speaker.slash")
                }
                .focused($focus, equals: .sound)
                Button { input(); step(1) } label: { Label("下一支", systemImage: "chevron.right") }
                    .focused($focus, equals: .next).disabled(siblings.count < 2)
            }
            if autoReturn > 0, siblings.count > 1 {
                Text("\(autoReturn) 分鐘沒有操作會回到監控牆").font(.system(size: 24)).foregroundStyle(.white)
            }
        }
        .padding(.bottom, 60)
        .frame(maxWidth: .infinity)
        .background(LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom))
        .focusSection()
        .transition(.opacity)
    }

    private func input() { lastInput = Date(); onInput() }

    private func show() {
        controls = true
        Task { focus = .lookback }
    }

    private func hide() {
        controls = false
        Task { focus = .stage }
    }

    private func step(_ n: Int) {
        guard siblings.count > 1 else { return }
        // 從書籤來的攝影機可能不在這面監控牆上：換到牆上的第一支
        guard let i = siblings.firstIndex(of: ref) else { onSwitch(siblings[0]); return }
        onSwitch(siblings[(i + n + siblings.count) % siblings.count])
    }
}
