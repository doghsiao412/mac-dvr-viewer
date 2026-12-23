import AVFoundation
import CoreMedia
import CoreVideo
import SwiftUI

/// 把解碼後的 CVPixelBuffer 立即顯示在 AVSampleBufferDisplayLayer 上。
/// 可在任何執行緒呼叫 `enqueue`（解碼執行緒直接送，不經主執行緒）。
final class VideoRenderer: @unchecked Sendable {
    let layer = AVSampleBufferDisplayLayer()
    private let lock = NSLock()
    private var format: CMVideoFormatDescription?
    private var _last: CVPixelBuffer?
    private var _lastTime: Date?
    /// 掛著這個圖層的畫面，最後一個是目前顯示的
    @MainActor private var hosts: [HostRef] = []

    init() {
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = CGColor(gray: 0, alpha: 1)
    }

    var lastPixelBuffer: CVPixelBuffer? { lock.withLock { _last } }
    var lastTime: Date? { lock.withLock { _lastTime } }

    func enqueue(_ pb: CVPixelBuffer, time: Date) {
        let fmt: CMVideoFormatDescription? = lock.withLock {
            _last = pb
            _lastTime = time
            if let f = format, CMVideoFormatDescriptionMatchesImageBuffer(f, imageBuffer: pb) { return f }
            var nf: CMVideoFormatDescription?
            CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pb, formatDescriptionOut: &nf)
            format = nf
            return nf
        }
        guard let fmt else { return }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()),
                                        decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pb, formatDescription: fmt,
                                                       sampleTiming: &timing, sampleBufferOut: &sample) == noErr,
              let sample else { return }
        if let atts = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: true),
           CFArrayGetCount(atts) > 0 {
            let dict = unsafeBitCast(CFArrayGetValueAtIndex(atts, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(dict, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
                                 Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        let renderer = layer.sampleBufferRenderer
        if renderer.status == .failed { renderer.flush() }
        renderer.enqueue(sample)
    }

    func clear() {
        lock.withLock { _last = nil; _lastTime = nil }
        layer.sampleBufferRenderer.flush(removingDisplayedImage: true, completionHandler: nil)
    }

    func setAspect(_ a: VideoAspect) {
        switch a {
        case .fit: layer.videoGravity = .resizeAspect
        case .fill: layer.videoGravity = .resizeAspectFill
        case .stretch: layer.videoGravity = .resize
        }
    }
}

/// 承載影像圖層的 View
@MainActor
protocol VideoLayerHost: AnyObject {
    var rootLayer: CALayer? { get }
    func layoutVideo()
}

private struct HostRef { weak var host: (any VideoLayerHost)? }

/// 同一個圖層只能掛在一個畫面上。放大時會借用分割畫面那一格的串流，圖層就被放大畫面拿走；
/// 放大畫面關閉時要還給原本那一格，否則那格連線正常卻一直全黑。
extension VideoRenderer {
    @MainActor
    func attach(to host: any VideoLayerHost) {
        hosts.removeAll { $0.host == nil || $0.host === host }
        hosts.append(HostRef(host: host))
        place(in: host)
    }

    @MainActor
    func detach(from host: any VideoLayerHost) {
        hosts.removeAll { $0.host == nil || $0.host === host }
        guard let root = host.rootLayer, layer.superlayer === root else { return }   // 已經被別的畫面拿走
        if let previous = hosts.last?.host { place(in: previous) } else { layer.removeFromSuperlayer() }
    }

    @MainActor
    private func place(in host: any VideoLayerHost) {
        host.rootLayer?.addSublayer(layer)
        host.layoutVideo()
    }
}

/// SwiftUI 包裝：承載 renderer 的 layer
#if os(macOS)
struct VideoSurface: NSViewRepresentable {
    let renderer: VideoRenderer
    var aspect: VideoAspect = .fit

    func makeNSView(context: Context) -> LayerHostView {
        let v = LayerHostView()
        v.wantsLayer = true
        v.layer = CALayer()
        v.layer?.backgroundColor = NSColor.black.cgColor
        renderer.setAspect(aspect)
        v.renderer = renderer
        return v
    }

    func updateNSView(_ v: LayerHostView, context: Context) {
        renderer.setAspect(aspect)
        v.renderer = renderer
        v.layoutVideo()
    }

    static func dismantleNSView(_ v: LayerHostView, coordinator: ()) { v.renderer = nil }

    /// 影像圖層永遠填滿這個 View。分割數改變時 SwiftUI 只改 frame，
    /// 不一定會呼叫 layout()，所以在 frame 改變時也同步（並讓圖層隨父層自動縮放）。
    final class LayerHostView: NSView, VideoLayerHost {
        var renderer: VideoRenderer? {
            didSet {
                guard oldValue !== renderer else { return }
                oldValue?.detach(from: self)
                renderer?.layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
                renderer?.attach(to: self)
            }
        }

        var rootLayer: CALayer? { layer }

        func layoutVideo() {
            guard let video = renderer?.layer, video.superlayer === layer, video.frame != bounds else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            video.frame = bounds
            CATransaction.commit()
        }

        override func layout() {
            super.layout()
            layoutVideo()
        }

        override func setFrameSize(_ newSize: NSSize) {
            super.setFrameSize(newSize)
            layoutVideo()
        }
    }
}
#else
struct VideoSurface: UIViewRepresentable {
    let renderer: VideoRenderer
    var aspect: VideoAspect = .fit

    func makeUIView(context: Context) -> LayerHostView {
        let v = LayerHostView()
        v.backgroundColor = .black
        renderer.setAspect(aspect)
        v.renderer = renderer
        return v
    }

    func updateUIView(_ v: LayerHostView, context: Context) {
        renderer.setAspect(aspect)
        v.renderer = renderer
    }

    static func dismantleUIView(_ v: LayerHostView, coordinator: ()) { v.renderer = nil }

    final class LayerHostView: UIView, VideoLayerHost {
        var renderer: VideoRenderer? {
            didSet {
                guard oldValue !== renderer else { return }
                oldValue?.detach(from: self)
                renderer?.attach(to: self)
            }
        }

        var rootLayer: CALayer? { layer }

        func layoutVideo() {
            guard let video = renderer?.layer, video.superlayer === layer else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            video.frame = bounds
            CATransaction.commit()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            layoutVideo()
        }
    }
}
#endif
