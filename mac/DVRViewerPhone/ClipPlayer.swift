import AVFoundation
import Observation
import SwiftUI

/// 播放「下載項目」裡的 MP4：播放／暫停、倍速、跳轉與拖曳預覽
@Observable
@MainActor
final class ClipPlayer {
    @ObservationIgnored let player: AVPlayer
    private(set) var time: Double = 0
    private(set) var duration: Double
    private(set) var playing = false
    private(set) var speed: Float = 1
    private(set) var muted = false
    private(set) var error: String?
    /// 每次跳轉加一，讓自動收起重新計時
    private(set) var seekCount = 0

    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    /// 拖曳中：最新要去的位置；上一次跳轉完成後才送下一次
    @ObservationIgnored private var target: Double?
    @ObservationIgnored private var seeking = false
    @ObservationIgnored private var resumeAfterScrub = false
    private(set) var scrubbing = false

    init(url: URL, duration: Double) {
        self.duration = duration
        let item = AVPlayerItem(url: url)
        player = AVPlayer(playerItem: item)
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 10), queue: .main) { [weak self] t in
            MainActor.assumeIsolated {
                guard let self, !self.scrubbing, !self.seeking, t.seconds.isFinite else { return }
                self.time = min(t.seconds, self.duration)
            }
        }
        observations = [
            player.observe(\.timeControlStatus) { [weak self] p, _ in
                let on = p.timeControlStatus != .paused
                Task { @MainActor in self?.playing = on }
            },
            item.observe(\.status) { [weak self] i, _ in
                let failed = i.status == .failed ? (i.error?.localizedDescription ?? "無法播放") : nil
                let length = i.status == .readyToPlay ? i.duration.seconds : .nan
                Task { @MainActor in
                    self?.error = failed
                    if length.isFinite, length > 0 { self?.duration = length }
                }
            },
        ]
    }

    /// 離開播放畫面時呼叫
    func close() {
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        observations = []
    }

    func play() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        if time >= duration - 0.15 { seek(to: 0) }   // 播完了：從頭播
        player.defaultRate = speed
        player.play()
    }

    func togglePlay() { if playing { player.pause() } else { play() } }

    func setSpeed(_ s: Float) {
        speed = s
        player.defaultRate = s
        if playing { player.rate = s }
    }

    func setMuted(_ m: Bool) {
        muted = m
        player.isMuted = m
    }

    func skip(_ s: Double) { seek(to: time + s) }

    func seek(to t: Double) {
        let t = min(max(t, 0), duration)
        time = t
        target = t
        seekCount += 1
        if !seeking { chase() }
    }

    func beginScrub() {
        guard !scrubbing else { return }
        scrubbing = true
        resumeAfterScrub = playing
        player.pause()
    }

    func endScrub() {
        guard scrubbing else { return }
        scrubbing = false
        if resumeAfterScrub, time < duration - 0.15 { play() }
    }

    private func chase() {
        guard let t = target else { return }
        target = nil
        seeking = true
        player.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.seeking = false
                self.chase()
            }
        }
    }
}

/// 承載 AVPlayer 影像的 View
struct ClipSurface: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerView {
        let v = PlayerView()
        v.backgroundColor = .black
        v.playerLayer.player = player
        v.playerLayer.videoGravity = .resizeAspect
        return v
    }

    func updateUIView(_ v: PlayerView, context: Context) {
        if v.playerLayer.player !== player { v.playerLayer.player = player }
    }

    final class PlayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }
}
