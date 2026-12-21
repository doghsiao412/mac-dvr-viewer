import SwiftUI

/// 「下載項目」的播放器。直放：影像在上、控制與影片資訊在下；橫放或「全畫面」：與回放相同的滿版影像。
struct ClipPlayerView: View {
    let item: DownloadItem

    @Environment(DownloadLibrary.self) private var library
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var vSize
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var clip: ClipPlayer?
    @State private var fullScreen = false
    @State private var showControls = true
    @State private var barVisible = true
    @State private var sideSpaceForButtons = true
    @State private var wide = false
    @State private var awake = UUID()
    @State private var confirmDelete = false
    @State private var message: String?

    private let speeds: [Float] = [0.5, 1, 2, 4, 8]
    private var cinema: Bool { vSize == .compact || fullScreen }
    private var url: URL { library.videoURL(item) }

    var body: some View {
        NavigationStack {
            Group {
                if let clip { content(clip) } else { Color.black.ignoresSafeArea() }
            }
            .navigationTitle(item.cameraName)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("關閉", systemImage: "xmark", role: .close) { dismiss() } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("全畫面", systemImage: "arrow.up.left.and.arrow.down.right") { enterFullScreen() }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    ShareLink(item: url) { Label("分享或存到檔案", systemImage: "square.and.arrow.up") }
                    Menu {
                        Button { Task { message = await PhotoSaver.save(url) } } label: { Label("儲存到照片", systemImage: "photo.on.rectangle") }
                        Divider()
                        Button(role: .destructive) { confirmDelete = true } label: { Label("刪除", systemImage: "trash") }
                    } label: {
                        Label("更多", systemImage: "ellipsis")
                    }
                    .confirmationDialog("刪除這段影片？", isPresented: $confirmDelete, titleVisibility: .visible) {
                        Button("刪除", role: .destructive) {
                            dismiss()
                            library.delete([item.id])
                        }
                    } message: {
                        Text("會從這台裝置刪除，不影響 DVR 裡的錄影。")
                    }
                }
            }
        }
        .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {}
        .onAppear {
            guard clip == nil else { return }
            let c = ClipPlayer(url: url, duration: item.duration)
            clip = c
            c.play()
        }
        .onDisappear {
            clip?.close()
            PhoneOrientation.unlock()
            ScreenAwake.set(awake, false)
        }
        .onChange(of: clip?.playing) { _, on in ScreenAwake.set(awake, on == true) }
    }

    @ViewBuilder private func content(_ clip: ClipPlayer) -> some View {
        if cinema {
            CinemaLayout(showButtons: showControls || voiceOver, showBar: barVisible || voiceOver,
                         title: "\(item.cameraName)・\(item.dayText)", sideSpace: $sideSpaceForButtons) {
                let show = !barVisible
                withAnimation(.snappy) { showControls = show; barVisible = show }
            } video: { video(clip, badgeInset: $0) } leadingTop: {
                Button { leaveCinema() } label: {
                    CinemaButtonLabel(title: fullScreen ? "結束全畫面" : "關閉",
                                      systemImage: fullScreen ? "arrow.down.right.and.arrow.up.left" : "xmark")
                }
                .keyboardShortcut(.cancelAction)
            } leadingBottom: {
                speedMenu(clip).foregroundStyle(.white).cinemaButton()
            } trailingTop: {
                ShareLink(item: url) { CinemaButtonLabel(title: "分享或存到檔案", systemImage: "square.and.arrow.up") }
            } trailingBottom: {
                Button { clip.setMuted(!clip.muted) } label: {
                    CinemaButtonLabel(title: muteTitle(clip), systemImage: muteIcon(clip))
                }
                .disabled(!item.hasAudio)
            } bar: {
                HStack(spacing: 2) {
                    skipBack(clip)
                    Button { clip.togglePlay() } label: {
                        Image(systemName: clip.playing ? "pause.fill" : "play.fill").font(.title2).frame(width: 48, height: 44).contentShape(.rect)
                    }
                    .accessibilityLabel(clip.playing ? "暫停" : "播放")
                    .keyboardShortcut(.space, modifiers: [])
                    skipForward(clip)
                    slider(clip).padding(.horizontal, 6)
                    Text(clockText(clip) ?? DownloadItem.durationText(clip.time.rounded(.down)))
                        .font(.footnote.monospacedDigit().weight(.semibold)).lineLimit(1).fixedSize()
                }
            }
            .buttonStyle(.plain)
            // 播放中 4 秒沒有操作：收起蓋在影像上的時間軸（與回放相同）
            .task(id: AutoHide(visible: barVisible, playing: clip.playing, scrubbing: clip.scrubbing, speed: clip.speed, seek: clip.seekCount)) {
                guard barVisible, clip.playing, !clip.scrubbing, !voiceOver else { return }
                try? await Task.sleep(for: .seconds(4))
                guard !Task.isCancelled else { return }
                withAnimation(.snappy) {
                    barVisible = false
                    if !sideSpaceForButtons { showControls = false }
                }
            }
        } else {
            // 寬畫面（iPad 橫向、iPhone Duo 內螢幕）：資訊放右側，否則會被影像擠到看不見。
            // 用 AnyLayout 切換，影像 View 不會重建（重建會讓影像圖層變黑）
            let layout = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                VStack(spacing: 0) {
                    video(clip)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .background(.black, ignoresSafeAreaEdges: [])   // 不要把導覽列後面也塗黑
                        .layoutPriority(1)
                    controls(clip)
                        .padding(.horizontal)
                        .padding(.top, 12)
                        .frame(maxWidth: 700)
                }
                .frame(maxWidth: .infinity)
                .layoutPriority(1)
                details
                    // 只設左邊：右邊由系統避開 iPhone Duo 的右側按鈕欄（自訂會讓卡片伸到按鈕底下）
                    .contentMargins(.leading, wide ? 16 : nil, for: .scrollContent)
                    .frame(width: wide ? 320 : nil)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .onGeometryChange(for: Bool.self) { $0.size.width > 800 && $0.size.width > $0.size.height * 1.2 } action: { wide = $0 }
        }
    }

    private func video(_ clip: ClipPlayer, badgeInset: CGFloat = 0) -> some View {
        ZoomableVideo(surface: ClipSurface(player: clip.player), badgeInset: badgeInset)
            .overlay {
                if let e = clip.error {
                    Label(e, systemImage: "exclamationmark.triangle")
                        .font(.footnote).foregroundStyle(.white.opacity(0.85)).padding()
                }
            }
    }

    private func controls(_ clip: ClipPlayer) -> some View {
        VStack(spacing: 8) {
            if let t = clockText(clip) {
                Text(t).font(.title2.monospacedDigit().weight(.semibold))
                    .accessibilityLabel("錄影時間 \(t)")
            }
            slider(clip)
            HStack {
                Text(DownloadItem.durationText(clip.time.rounded(.down)))
                Spacer()
                Text(DownloadItem.durationText(clip.duration))
            }
            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            HStack {
                speedMenu(clip)
                Spacer()
                skipBack(clip)
                Spacer()
                Button { clip.togglePlay() } label: {
                    Image(systemName: clip.playing ? "pause.fill" : "play.fill").font(.title).frame(width: 56, height: 56)
                }
                .buttonStyle(.glass)
                .buttonBorderShape(.circle)
                .accessibilityLabel(clip.playing ? "暫停" : "播放")
                .keyboardShortcut(.space, modifiers: [])
                Spacer()
                skipForward(clip)
                Spacer()
                Button { clip.setMuted(!clip.muted) } label: {
                    Image(systemName: muteIcon(clip)).frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel(muteTitle(clip))
                .disabled(!item.hasAudio)
            }
        }
    }

    private var details: some View {
        List {
            LabeledContent("DVR", value: item.deviceName)
            LabeledContent("日期", value: item.dayText)
            LabeledContent("時間", value: item.timeRangeText)
            LabeledContent("解析度", value: "\(item.width)×\(item.height)")
            LabeledContent("檔案大小", value: DownloadItem.sizeText(item.bytes))
            if !item.hasAudio { LabeledContent("聲音", value: "無") }
            if item.hasGaps {
                Text("這段時間中有沒錄影的空檔，已自動略過；實際時間請看畫面上 DVR 的時間。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .listStyle(.insetGrouped)
    }

    // MARK: - 控制項

    private func slider(_ clip: ClipPlayer) -> some View {
        Slider(value: Binding(get: { min(clip.time, clip.duration) }, set: { clip.seek(to: $0) }),
               in: 0...max(clip.duration, 0.1)) {
            Text("播放位置")
        } onEditingChanged: { editing in
            if editing { clip.beginScrub() } else { clip.endScrub() }
        }
    }

    private func speedMenu(_ clip: ClipPlayer) -> some View {
        Menu {
            Picker("速度", selection: Binding(get: { clip.speed }, set: { clip.setSpeed($0) })) {
                ForEach(speeds, id: \.self) { Text(Self.speedText($0)).tag($0) }
            }
        } label: {
            Text(Self.speedText(clip.speed))
                .font(.subheadline.monospacedDigit().weight(.semibold))
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel("速度")
        .accessibilityValue(Self.speedText(clip.speed))
    }

    private func skipBack(_ clip: ClipPlayer) -> some View {
        Button { clip.skip(-10) } label: { Image(systemName: "gobackward.10").font(.title2).frame(minWidth: 44, minHeight: 44).contentShape(.rect) }
            .accessibilityLabel("倒退 10 秒")
            .keyboardShortcut(.leftArrow, modifiers: [])
    }

    private func skipForward(_ clip: ClipPlayer) -> some View {
        Button { clip.skip(10) } label: { Image(systemName: "goforward.10").font(.title2).frame(minWidth: 44, minHeight: 44).contentShape(.rect) }
            .accessibilityLabel("前進 10 秒")
            .keyboardShortcut(.rightArrow, modifiers: [])
    }

    private func muteTitle(_ clip: ClipPlayer) -> String { clip.muted ? "開啟聲音" : "關閉聲音" }
    private func muteIcon(_ clip: ClipPlayer) -> String { clip.muted || !item.hasAudio ? "speaker.slash.fill" : "speaker.wave.2.fill" }

    /// 目前畫面的錄影時間（DVR 時區）
    private func clockText(_ clip: ClipPlayer) -> String? {
        item.recordedTime(at: clip.time)?.formatted(.dateTime.hour().minute().second().inZone(item.timeZone))
    }

    private static func speedText(_ s: Float) -> String { s == 0.5 ? "0.5×" : "\(Int(s))×" }

    // MARK: - 全畫面

    private func enterFullScreen() {
        showControls = true
        barVisible = true
        withAnimation(.snappy) { fullScreen = true }
        PhoneOrientation.lockLandscape()
    }

    private func leaveCinema() {
        if fullScreen {
            withAnimation(.snappy) { fullScreen = false }
            PhoneOrientation.unlock()
        } else {
            dismiss()
        }
    }

    private struct AutoHide: Hashable {
        let visible, playing, scrubbing: Bool
        let speed: Float
        let seek: Int
    }
}
