// 產生 Apple TV 的分層圖示與 Top Shelf 圖片（圖案與 iPhone 版圖示相同）。
// 用法：swift tools/make-tv-icon.swift mac/DVRViewerTV/Assets.xcassets
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let root = URL(fileURLWithPath: CommandLine.arguments[1])
func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}
func json(_ o: Any, _ dir: URL) throws {
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    try JSONSerialization.data(withJSONObject: o, options: [.prettyPrinted, .sortedKeys]).write(to: dir.appending(path: "Contents.json"))
}
let info: [String: Any] = ["author": "xcode", "version": 1]

func render(_ w: Int, _ h: Int, opaque: Bool, to url: URL, _ draw: (CGContext, CGSize) -> Void) {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: (opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast).rawValue)!
    ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)   // 左上角為原點
    draw(ctx, CGSize(width: w, height: h))
    let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, ctx.makeImage()!, nil)
    precondition(CGImageDestinationFinalize(d))
}

func background(_ c: CGContext, _ s: CGSize) {
    let g = CGGradient(colorsSpace: nil, colors: [color(0x1E8ED8), color(0x1272B6), color(0x053A70)] as CFArray, locations: [0, 0.4, 1])!
    c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: s.height), options: [])
    c.setFillColor(color(0xFFFFFF, 0.1))
    c.fillEllipse(in: CGRect(x: -s.width * 0.3, y: -s.height * 0.8, width: s.width * 1.6, height: s.height * 1.22))
}

/// 攝影機與時間軸：原圖座標 1024×1024，圖案本身約 (162,329)–(870,872)
func camera(_ c: CGContext, _ s: CGSize) {
    c.saveGState()
    let k = s.height * 0.62 / 543
    c.translateBy(x: s.width / 2, y: s.height / 2); c.scaleBy(x: k, y: k); c.translateBy(x: -516, y: -600.5)
    c.setFillColor(color(0xFFFFFF))
    c.addPath(CGPath(roundedRect: CGRect(x: 162, y: 329, width: 521, height: 370), cornerWidth: 74, cornerHeight: 74, transform: nil)); c.fillPath()
    c.addLines(between: [CGPoint(x: 708, y: 463), CGPoint(x: 870, y: 372), CGPoint(x: 870, y: 656), CGPoint(x: 708, y: 562)]); c.closePath(); c.fillPath()
    c.setFillColor(color(0x1569A8)); c.fillEllipse(in: CGRect(x: 323, y: 415, width: 199, height: 199))
    c.setFillColor(color(0x7BCBFF)); c.fillEllipse(in: CGRect(x: 379, y: 471, width: 87, height: 87))
    c.setFillColor(color(0xFF6F50)); c.fillEllipse(in: CGRect(x: 209, y: 361, width: 54, height: 54))
    c.setFillColor(color(0xE1E8F0))
    c.addPath(CGPath(roundedRect: CGRect(x: 162, y: 805, width: 708, height: 31), cornerWidth: 15.5, cornerHeight: 15.5, transform: nil)); c.fillPath()
    c.setFillColor(color(0xFF6F50)); c.fill(CGRect(x: 553, y: 770, width: 17, height: 102))
    c.restoreGState()
}

func imageset(_ dir: URL, _ w: Int, _ h: Int, scales: [Int], opaque: Bool, _ draw: (CGContext, CGSize) -> Void) throws {
    try json(["info": info, "images": scales.map { ["idiom": "tv", "scale": "\($0)x", "filename": "image@\($0)x.png"] }], dir)
    for k in scales { render(w * k, h * k, opaque: opaque, to: dir.appending(path: "image@\(k)x.png"), draw) }
}

func stack(_ dir: URL, _ w: Int, _ h: Int, scales: [Int]) throws {
    try json(["info": info, "layers": ["Front", "Back"].map { ["filename": "\($0).imagestacklayer"] }], dir)
    for (name, opaque, draw) in [("Front", false, camera), ("Back", true, background)] {
        let l = dir.appending(path: "\(name).imagestacklayer")
        try json(["info": info], l)
        try imageset(l.appending(path: "Content.imageset"), w, h, scales: scales, opaque: opaque, draw)
    }
}

try? FileManager.default.removeItem(at: root)
try json(["info": info], root)
let brand = root.appending(path: "App Icon & Top Shelf Image.brandassets")
try json(["info": info, "assets": [
    ["role": "primary-app-icon", "idiom": "tv", "size": "1280x768", "filename": "App Icon - App Store.imagestack"],
    ["role": "primary-app-icon", "idiom": "tv", "size": "400x240", "filename": "App Icon.imagestack"],
    ["role": "top-shelf-image-wide", "idiom": "tv", "size": "2320x720", "filename": "Top Shelf Image Wide.imageset"],
    ["role": "top-shelf-image", "idiom": "tv", "size": "1920x720", "filename": "Top Shelf Image.imageset"],
]], brand)
try stack(brand.appending(path: "App Icon - App Store.imagestack"), 1280, 768, scales: [1])
try stack(brand.appending(path: "App Icon.imagestack"), 400, 240, scales: [1, 2])
let shelf: (CGContext, CGSize) -> Void = { background($0, $1); camera($0, $1) }
try imageset(brand.appending(path: "Top Shelf Image Wide.imageset"), 2320, 720, scales: [1, 2], opaque: true, shelf)
try imageset(brand.appending(path: "Top Shelf Image.imageset"), 1920, 720, scales: [1, 2], opaque: true, shelf)
