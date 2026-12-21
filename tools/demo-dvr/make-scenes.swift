// 產生模擬 DVR 用的合成影像（插畫場景，沒有任何真實畫面）。
//
// 用法：swiftc -O tools/demo-dvr/make-scenes.swift -o <暫存路徑>/make-scenes && <暫存路徑>/make-scenes <輸出資料夾> [--png]
//
// 每個場景 24 秒、15 fps、每秒一個關鍵幀，頭尾相接；主串流 1280×720、子串流 640×360，H.264。
// 輸出 chN-main.dat／chN-sub.dat：重複的〔u32 長度（little-endian）｜u8 關鍵幀｜Annex-B 資料〕。
import AppKit
import CoreMedia
import VideoToolbox

let loopSeconds = 24, fps = 15
let W: CGFloat = 1280, H: CGFloat = 720
let frameCount = loopSeconds * fps

// MARK: - 繪圖工具（原點在左上角）

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: a)
}

extension CGContext {
    func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ c: CGColor, r: CGFloat = 0) {
        setFillColor(c)
        if r > 0 {
            addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: min(r, w / 2), cornerHeight: min(r, h / 2), transform: nil))
            fillPath()
        } else { fill(CGRect(x: x, y: y, width: w, height: h)) }
    }
    func oval(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ c: CGColor) {
        setFillColor(c); fillEllipse(in: CGRect(x: x - w / 2, y: y - h / 2, width: w, height: h))
    }
    func poly(_ p: [(CGFloat, CGFloat)], _ c: CGColor) {
        setFillColor(c); beginPath(); move(to: CGPoint(x: p[0].0, y: p[0].1))
        p.dropFirst().forEach { addLine(to: CGPoint(x: $0.0, y: $0.1)) }
        closePath(); fillPath()
    }
    func line(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ c: CGColor, _ w: CGFloat) {
        setStrokeColor(c); setLineWidth(w); setLineCap(.round)
        move(to: CGPoint(x: x1, y: y1)); addLine(to: CGPoint(x: x2, y: y2)); strokePath()
    }
    func gradient(_ y1: CGFloat, _ y2: CGFloat, _ a: CGColor, _ b: CGColor) {
        saveGState(); clip(to: CGRect(x: 0, y: y1, width: W, height: y2 - y1))
        let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [a, b] as CFArray, locations: nil)!
        drawLinearGradient(g, start: CGPoint(x: 0, y: y1), end: CGPoint(x: 0, y: y2), options: [])
        restoreGState()
    }
    func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ c: CGColor) {
        let l = CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: [
            .font: NSFont.systemFont(ofSize: size, weight: .semibold), .foregroundColor: NSColor(cgColor: c)!]))
        saveGState(); textMatrix = CGAffineTransform(scaleX: 1, y: -1); textPosition = CGPoint(x: x, y: y); CTLineDraw(l, self); restoreGState()
    }
}

func clamp(_ v: CGFloat, _ a: CGFloat = 0, _ b: CGFloat = 1) -> CGFloat { min(max(v, a), b) }
/// t 在 [a, b] 之間由 0 平滑到 1
func ease(_ t: CGFloat, _ a: CGFloat, _ b: CGFloat) -> CGFloat { let x = clamp((t - a) / (b - a)); return x * x * (3 - 2 * x) }
/// 每個循環剛好 n 週的正弦
func wave(_ t: CGFloat, _ n: Int, _ phase: CGFloat = 0) -> CGFloat { sin(2 * .pi * (t * CGFloat(n) / CGFloat(loopSeconds) + phase)) }

/// 走路的人：(x, y) 是腳底中央，s 為身高（px）
func person(_ g: CGContext, _ x: CGFloat, _ y: CGFloat, _ s: CGFloat, _ t: CGFloat, shirt: UInt32, pants: UInt32, walking: Bool = true, box: Bool = false) {
    let sw = walking ? wave(t, loopSeconds * 2) : 0, a = abs(sw)
    let hip = y - s * 0.46, neck = y - s * 0.80 - a * s * 0.01
    g.oval(x, y, s * 0.42, s * 0.07, rgb(0x000000, 0.18))
    g.line(x, hip, x + sw * s * 0.13, y - s * 0.02, rgb(pants), s * 0.085)
    g.line(x, hip, x - sw * s * 0.13, y - s * 0.02, rgb(pants), s * 0.085)
    g.rect(x - s * 0.095, neck, s * 0.19, s * 0.37, rgb(shirt), r: s * 0.07)
    if box {
        g.rect(x - s * 0.15, neck + s * 0.12, s * 0.30, s * 0.19, rgb(0xC79A63), r: 3)
        g.rect(x - s * 0.02, neck + s * 0.12, s * 0.04, s * 0.19, rgb(0xE3C08F))
    } else {
        g.line(x - s * 0.09, neck + s * 0.06, x - s * 0.13 - sw * s * 0.07, neck + s * 0.31, rgb(shirt), s * 0.055)
        g.line(x + s * 0.09, neck + s * 0.06, x + s * 0.13 + sw * s * 0.07, neck + s * 0.31, rgb(shirt), s * 0.055)
    }
    g.oval(x, neck - s * 0.085, s * 0.14, s * 0.16, rgb(0xE8B995))
    g.setFillColor(rgb(0x3B2A20)); g.fill(CGRect(x: x - s * 0.07, y: neck - s * 0.165, width: s * 0.14, height: s * 0.05))
    g.oval(x, neck - s * 0.12, s * 0.145, s * 0.11, rgb(0x3B2A20))
    g.oval(x, neck - s * 0.075, s * 0.125, s * 0.12, rgb(0xE8B995))
}

func tree(_ g: CGContext, _ x: CGFloat, _ y: CGFloat, _ s: CGFloat, _ t: CGFloat, _ c: UInt32 = 0x4F8A4B) {
    let k = wave(t, 4, x / 700) * s * 0.02
    g.oval(x, y, s * 0.7, s * 0.09, rgb(0, 0.15))
    g.line(x, y, x + k * 0.5, y - s * 0.55, rgb(0x6B4B34), s * 0.07)
    g.oval(x + k, y - s * 0.72, s * 0.62, s * 0.56, rgb(c))
    g.oval(x - s * 0.2 + k, y - s * 0.58, s * 0.40, s * 0.36, rgb(c))
    g.oval(x + s * 0.22 + k, y - s * 0.60, s * 0.42, s * 0.38, rgb(c))
    g.oval(x - s * 0.08 + k * 1.3, y - s * 0.80, s * 0.32, s * 0.26, rgb(0xFFFFFF, 0.10))
}

/// 側面的車：(x, y) 是輪胎著地中央
func car(_ g: CGContext, _ x: CGFloat, _ y: CGFloat, _ s: CGFloat, _ c: UInt32, wheel: CGFloat = 0, lights: Bool = false) {
    g.oval(x, y, s * 1.08, s * 0.09, rgb(0, 0.22))
    g.poly([(x - s * 0.27, y - s * 0.22), (x - s * 0.17, y - s * 0.39), (x + s * 0.14, y - s * 0.39), (x + s * 0.27, y - s * 0.22)], rgb(c))
    g.poly([(x - s * 0.22, y - s * 0.22), (x - s * 0.145, y - s * 0.355), (x - s * 0.02, y - s * 0.355), (x - s * 0.02, y - s * 0.22)], rgb(0xBFD9E6))
    g.poly([(x + s * 0.01, y - s * 0.22), (x + s * 0.01, y - s * 0.355), (x + s * 0.125, y - s * 0.355), (x + s * 0.215, y - s * 0.22)], rgb(0xBFD9E6))
    g.rect(x - s * 0.5, y - s * 0.24, s, s * 0.17, rgb(c), r: s * 0.05)
    g.rect(x - s * 0.5, y - s * 0.13, s, s * 0.05, rgb(0, 0.18), r: s * 0.02)
    g.rect(x + s * 0.455, y - s * 0.205, s * 0.045, s * 0.045, rgb(lights ? 0xFFF3B0 : 0xE6E6E6), r: 3)
    g.rect(x - s * 0.5, y - s * 0.205, s * 0.035, s * 0.045, rgb(0xC0392B), r: 3)
    for wx in [x - s * 0.29, x + s * 0.29] {
        g.oval(wx, y - s * 0.08, s * 0.17, s * 0.17, rgb(0x22262B)); g.oval(wx, y - s * 0.08, s * 0.09, s * 0.09, rgb(0xB9C0C7))
        g.line(wx - cos(wheel) * s * 0.04, y - s * 0.08 - sin(wheel) * s * 0.04, wx + cos(wheel) * s * 0.04, y - s * 0.08 + sin(wheel) * s * 0.04, rgb(0x6D757D), s * 0.012)
    }
}

// MARK: - 場景（t：0–24 秒）

/// 1 大門：有人送包裹
func entrance(_ g: CGContext, _ t: CGFloat) {
    g.gradient(0, 420, rgb(0x9CCBE8), rgb(0xDCEEF5))
    let cx = (t / 24 * 1700).truncatingRemainder(dividingBy: 1700) - 200
    for (dx, y, s) in [(0, 90, 1.0), (850, 60, 0.8), (-850, 60, 0.8), (1700, 90, 1.0), (-1700, 90, 1.0)] as [(CGFloat, CGFloat, CGFloat)] {
        for (ox, oy, w) in [(0, 0, 150), (55, 12, 120), (-55, 14, 110)] as [(CGFloat, CGFloat, CGFloat)] { g.oval(cx + dx + ox * s, y + oy, w * s, 46 * s, rgb(0xFFFFFF, 0.75)) }
    }
    g.rect(0, 420, W, 300, rgb(0x8DB56F)); g.rect(0, 420, W, 18, rgb(0x7BA35E))
    // 房子
    g.poly([(250, 190), (640, 50), (1030, 190)], rgb(0x7A4B3A)); g.poly([(300, 190), (640, 70), (980, 190)], rgb(0x8E5A46))
    g.rect(290, 190, 700, 290, rgb(0xF0E6D6)); g.rect(290, 455, 700, 25, rgb(0xB9AB98))
    for x in [345, 805] as [CGFloat] {
        g.rect(x - 8, 242, 146, 126, rgb(0xFFFFFF)); g.rect(x, 250, 130, 110, rgb(0x9FC3D6))
        g.poly([(x, 330), (x + 80, 250), (x + 110, 250), (x, 358)], rgb(0xFFFFFF, 0.25)); g.rect(x + 62, 250, 6, 110, rgb(0xFFFFFF)); g.rect(x, 302, 130, 6, rgb(0xFFFFFF))
        g.rect(x - 8, 368, 146, 14, rgb(0xA87452)); for i in 0..<6 { g.oval(x + 10 + CGFloat(i) * 23, 364 + wave(t, 6, CGFloat(i) / 6) * 1.5, 20, 18, rgb([0xE0637A, 0xF2B84B, 0xE88FB0][i % 3])) }
    }
    let open = ease(t, 9.0, 10.0) - ease(t, 14.5, 15.5)
    g.rect(568, 250, 144, 230, rgb(0xFFFFFF)); g.rect(580, 262, 120, 218, rgb(0x3E332B)); g.rect(580, 262, 120, 218, rgb(0xFFD98A, 0.55 * open))
    if open > 0.3 { person(g, 640, 478, 176, t, shirt: 0xB65C7A, pants: 0x4A4F63, walking: false) }
    let dw = 120 * (1 - open * 0.82)
    g.rect(580, 262, dw, 218, rgb(0x2F6E73)); g.rect(580 + dw * 0.15, 282, dw * 0.7, 76, rgb(0x3D868B), r: 4); g.rect(580 + dw * 0.15, 376, dw * 0.7, 84, rgb(0x3D868B), r: 4); g.oval(580 + dw * 0.9, 378, 9, 9, rgb(0xF2C14E))
    g.rect(736, 280, 18, 34, rgb(0x4B4B4B), r: 4); g.oval(745, 300, 14, 20, rgb(0xFFE7A3))
    // 步道
    g.poly([(560, 480), (720, 480), (900, 720), (380, 720)], rgb(0xD5CDBF)); for i in 0..<4 { let y = 505 + CGFloat(i * i) * 11 + CGFloat(i) * 26, k = (y - 480) / 240; g.line(560 - 180 * k, y, 720 + 180 * k, y, rgb(0xB9B0A1), 3) }
    tree(g, 130, 520, 330, t); tree(g, 1160, 540, 370, t, 0x5B9552)
    for x in [270, 470, 800, 1010] as [CGFloat] { g.oval(x, 486, 110, 52, rgb(0x5C8F4F)); g.oval(x + 26, 478, 70, 44, rgb(0x6BA35B)) }
    // 送貨員：右下走到門口，放下包裹後離開
    let inn = ease(t, 2, 9), out = ease(t, 14, 21)
    if t > 1.8 && t < 21.2 {
        let k = inn - out, x = 1000 - 320 * k, y = 735 - 235 * k, moving = (t > 2 && t < 9) || (t > 14 && t < 21)
        if t < 11.5 { person(g, x, y, 300 - 112 * k, t, shirt: 0x3C6FB0, pants: 0x2D3444, walking: moving, box: true) }
        else { person(g, x, y, 300 - 112 * k, t, shirt: 0x3C6FB0, pants: 0x2D3444, walking: moving) }
    }
}

/// 2 停車場：車子開進來、停一下再離開
func parking(_ g: CGContext, _ t: CGFloat) {
    g.gradient(0, 250, rgb(0xB7D6E6), rgb(0xE7EFF0))
    for (x, w, h, c) in [(0, 210, 150, 0xA9B7C0), (190, 150, 200, 0x94A6B2), (330, 240, 120, 0xB6C1C7), (560, 170, 185, 0x9DAEB9), (720, 260, 140, 0xAEBBC3), (960, 150, 210, 0x90A2AF), (1100, 200, 155, 0xA9B7C0)] as [(CGFloat, CGFloat, CGFloat, UInt32)] {
        g.rect(x, 250 - h, w, h, rgb(c)); var wy = 250 - h + 18
        while wy < 230 { var wx = x + 16; while wx < x + w - 20 { g.rect(wx, wy, 14, 16, rgb(0xE8F1F4, 0.65)); wx += 30 }; wy += 30 }
    }
    g.rect(0, 246, W, 34, rgb(0x7FA567)); for i in 0..<9 { tree(g, 70 + CGFloat(i) * 145, 272, 120, t, i % 2 == 0 ? 0x4F8A4B : 0x639E57) }
    g.gradient(280, 720, rgb(0x6A7078), rgb(0x565B63))
    g.rect(0, 280, W, 12, rgb(0xC9CDD0))
    for i in 0...6 { let x = 60 + CGFloat(i) * 195; g.poly([(x, 300), (x + 8, 300), (x - 12, 440), (x - 22, 440)], rgb(0xF4F4F0)) }
    car(g, 150, 412, 168, 0x2E6F9E); car(g, 345, 412, 168, 0xD9DDE0); car(g, 735, 412, 168, 0x8A3B3B); car(g, 1125, 412, 168, 0x3E4A52)
    for i in 0..<6 { g.rect(40 + CGFloat(i) * 220, 540, 120, 9, rgb(0xF2C94C), r: 4) }
    let blink = t > 9 && t < 15 && Int(t * 2) % 2 == 0
    if t < 9.2 { let x = -260 + 860 * ease(t, 1, 8.8); car(g, x, 670, 330, 0x2F8F6B, wheel: x / 26, lights: true) }
    else if t < 15 { car(g, 600, 670, 330, 0x2F8F6B, wheel: 600 / 26, lights: true); if blink { g.oval(600 + 160, 604, 22, 16, rgb(0xFFB020)); g.oval(600 - 160, 604, 22, 16, rgb(0xFFB020)) } }
    else { let x = 600 + 960 * ease(t, 15, 22.5); car(g, x, 670, 330, 0x2F8F6B, wheel: x / 26, lights: true) }
    let px = 1360 - 1500 * ((t + 4).truncatingRemainder(dividingBy: 24) / 24); person(g, px, 505, 118, t, shirt: 0xE07A3F, pants: 0x39424E)
}

/// 3 走廊：有人由遠走近，轉進右邊的門
func hallway(_ g: CGContext, _ t: CGFloat) {
    let vx: CGFloat = 640, vy: CGFloat = 300
    func p(_ x: CGFloat, _ y: CGFloat, _ d: CGFloat) -> (CGFloat, CGFloat) { (vx + (x - vx) * d, vy + (y - vy) * d) }
    g.poly([(0, 0), (W, 0), p(W, 0, 0.16), p(0, 0, 0.16)], rgb(0xF2F0EA)); g.poly([(0, 720), (W, 720), p(W, 720, 0.16), p(0, 720, 0.16)], rgb(0xB48C63))
    g.poly([(0, 0), p(0, 0, 0.16), p(0, 720, 0.16), (0, 720)], rgb(0xDCE3E2)); g.poly([(W, 0), p(W, 0, 0.16), p(W, 720, 0.16), (W, 720)], rgb(0xCBD5D4))
    let a = p(0, 0, 0.16), b = p(W, 720, 0.16); g.rect(a.0, a.1, b.0 - a.0, b.1 - a.1, rgb(0xE9EDEA)); g.rect(vx - 40, vy - 22, 80, 70, rgb(0xA9D3E6)); g.rect(vx - 2, vy - 22, 4, 70, rgb(0xFFFFFF))
    for i in 1..<9 { let x = CGFloat(i) * 160; g.setStrokeColor(rgb(0x9A7450, 0.7)); g.setLineWidth(2); let q = p(x, 720, 0.16); g.move(to: CGPoint(x: x, y: 720)); g.addLine(to: CGPoint(x: q.0, y: q.1)); g.strokePath() }
    for (d1, d2) in [(1.0, 0.72), (0.56, 0.42), (0.34, 0.27)] as [(CGFloat, CGFloat)] { g.poly([p(470, 0, d1), p(810, 0, d1), p(810, 0, d2), p(470, 0, d2)], rgb(0xFFFFFF)); g.poly([p(430, 720, d1), p(850, 720, d1), p(850, 720, d2), p(430, 720, d2)], rgb(0xFFFFFF, 0.13)) }
    for (d1, d2, c) in [(0.90, 0.68, 0x4E7F8C), (0.52, 0.40, 0x4E7F8C), (0.32, 0.26, 0x4E7F8C)] as [(CGFloat, CGFloat, UInt32)] {
        g.poly([p(0, 150, d1), p(0, 150, d2), p(0, 720, d2), p(0, 720, d1)], rgb(c)); g.poly([p(W, 150, d1), p(W, 150, d2), p(W, 720, d2), p(W, 720, d1)], rgb(c))
        let k1 = p(0, 440, d2 + (d1 - d2) * 0.15), k2 = p(W, 440, d2 + (d1 - d2) * 0.15); g.oval(k1.0, k1.1, 12 * d1, 12 * d1, rgb(0xE8D9A0)); g.oval(k2.0, k2.1, 12 * d1, 12 * d1, rgb(0xE8D9A0))
    }
    // 盆栽
    let q = p(215, 700, 0.62); g.rect(q.0 - 24, q.1 - 60, 48, 60, rgb(0xC4704F), r: 6); for i in 0..<7 { let an = -CGFloat.pi * (0.15 + 0.7 * CGFloat(i) / 6); g.line(q.0, q.1 - 58, q.0 + cos(an) * 66, q.1 - 60 + sin(an) * (88 + wave(t, 3, CGFloat(i) / 7) * 3), rgb(i % 2 == 0 ? 0x3F8A55 : 0x57A56B), 11) }
    let d = 0.2 + 0.56 * pow(clamp((t - 2) / 13), 1.4)
    if t > 2 && t < 17.4 {
        let s = ease(t, 15, 17.3), f = p(600, 690, d); g.saveGState()
        if s > 0 { let e = p(W, 0, 0.785); g.clip(to: CGRect(x: 0, y: 0, width: e.0, height: H)) }
        person(g, f.0 + s * 560, f.1 + s * 8, 560 * d, t, shirt: 0x6A5ACD, pants: 0x2F3542); g.restoreGState()
    }
}

/// 4 倉庫：堆高機來回搬貨
func warehouse(_ g: CGContext, _ t: CGFloat) {
    g.gradient(0, 480, rgb(0xC3CBD1), rgb(0xDDE2E4)); g.gradient(480, 720, rgb(0xA7ACAF), rgb(0x8D9396))
    for i in 0..<5 { let x = 90 + CGFloat(i) * 260; g.line(x + 60, 0, x + 60, 38, rgb(0x59626A), 4); g.poly([(x + 25, 62), (x + 95, 62), (x + 78, 36), (x + 42, 36)], rgb(0x4A545C)); g.oval(x + 60, 64, 60, 12, rgb(0xFFF6D0)) }
    let colors: [UInt32] = [0xC99A62, 0xB98650, 0xD8AE78, 0x8FA9B8, 0xC98B5C]
    for s in 0..<3 {
        let x = 50 + CGFloat(s) * 410
        for l in 0..<3 {
            let y = 200 + CGFloat(l) * 125; var bx = x + 16
            for b in 0..<4 { let n = (s * 7 + l * 5 + b * 3) % 5, w = 62 + CGFloat(n) * 6, h = 58 + CGFloat((n * 3 + b) % 5) * 7; g.rect(bx, y - h, w, h, rgb(colors[(n + b) % 5]), r: 3); g.rect(bx + w * 0.42, y - h, w * 0.16, h, rgb(0xFFFFFF, 0.22)); bx += w + 6 }
            g.rect(x, y, 360, 12, rgb(0xE07B39))
        }
        for px in [x, x + 352] { g.rect(px, 110, 10, 380, rgb(0x2F5D8A)) }
    }
    g.poly([(0, 560), (W, 560), (W, 572), (0, 572)], rgb(0xF2C94C)); g.poly([(0, 700), (W, 700), (W, 714), (0, 714)], rgb(0xF2C94C))
    // 堆高機：右→左，停下升降貨物，再倒車回去
    let go = ease(t, 1, 9), back = ease(t, 14, 22.5), x = 1130 - 760 * (go - back), lift = (ease(t, 9.4, 11.4) - ease(t, 12.2, 13.8)) * 150
    g.oval(x + 20, 676, 330, 26, rgb(0, 0.22)); g.rect(x - 118, 420, 14, 240, rgb(0x3A4148)); g.rect(x - 98, 420, 10, 240, rgb(0x59626A))
    g.rect(x - 235, 646 - lift, 130, 10, rgb(0x3A4148)); g.rect(x - 230, 556 - lift, 110, 90, rgb(0xC99A62), r: 4); g.rect(x - 184, 556 - lift, 18, 90, rgb(0xE8CFA8))
    g.rect(x - 90, 556, 230, 94, rgb(0xF0A830), r: 14); g.rect(x + 70, 530, 74, 70, rgb(0xD98E1C), r: 10)
    g.line(x - 70, 556, x - 52, 432, rgb(0x3A4148), 9); g.line(x + 72, 540, x + 60, 432, rgb(0x3A4148), 9); g.rect(x - 66, 424, 140, 12, rgb(0x3A4148), r: 4)
    g.oval(x + 6, 470, 38, 40, rgb(0xE8B995)); g.rect(x - 14, 444, 40, 20, rgb(0xF4D03F), r: 9); g.rect(x - 14, 490, 46, 66, rgb(0x2F6FA8), r: 12); g.line(x + 4, 508, x - 40, 532, rgb(0x2F6FA8), 12)
    for wx in [x - 52, x + 92] { g.oval(wx, 650, 62, 62, rgb(0x22262B)); g.oval(wx, 650, 28, 28, rgb(0xB9C0C7)); let a = x / 31; g.line(wx - cos(a) * 12, 650 - sin(a) * 12, wx + cos(a) * 12, 650 + sin(a) * 12, rgb(0x59626A), 4) }
    if Int(t * 2) % 2 == 0 { g.oval(x + 4, 416, 20, 14, rgb(0xFF8C1A)) }
}

/// 5 庭院：貓咪散步、蝴蝶、池塘
func garden(_ g: CGContext, _ t: CGFloat) {
    g.gradient(0, 260, rgb(0xF7D9B0), rgb(0xFCEBD2)); g.oval(1010, 120, 100, 100, rgb(0xFFF4D6))
    g.poly([(0, 260), (0, 190), (220, 130), (480, 215), (760, 140), (1050, 220), (1280, 150), (1280, 260)], rgb(0xB8CBA0))
    g.gradient(255, 720, rgb(0x9CC27A), rgb(0x79A85C))
    for i in 0..<33 { let x = CGFloat(i) * 40; g.rect(x + 4, 205, 28, 96, rgb(0xF6EFE2), r: 6); g.poly([(x + 4, 212), (x + 18, 192), (x + 32, 212)], rgb(0xF6EFE2)) }
    g.rect(0, 232, W, 9, rgb(0xE2D8C6)); g.rect(0, 272, W, 9, rgb(0xE2D8C6))
    tree(g, 190, 420, 360, t); tree(g, 1110, 390, 300, t, 0xD98C5F)
    g.oval(860, 560, 400, 150, rgb(0xB9AF9C)); g.oval(860, 556, 370, 128, rgb(0x6FB3C8))
    for i in 0..<3 { let k = (t / 4 + CGFloat(i) / 3).truncatingRemainder(dividingBy: 1); g.setStrokeColor(rgb(0xFFFFFF, 0.55 * (1 - k))); g.setLineWidth(3); g.strokeEllipse(in: CGRect(x: 800 - 85 * k, y: 552 - 24 * k, width: 170 * k, height: 48 * k)) }
    for (i, c) in ([0xF07B3F, 0xFFFFFF, 0xE84A3C] as [UInt32]).enumerated() { let a = 2 * CGFloat.pi * (t / 12 + CGFloat(i) / 3), x = 870 + cos(a) * 120, y = 562 + sin(a) * 34; g.oval(x, y, 40, 14, rgb(c, 0.9)); g.poly([(x + sin(a) * 16, y), (x + sin(a) * 32, y - 8), (x + sin(a) * 32, y + 8)], rgb(c, 0.9)) }
    for i in 0..<16 { let x = 60 + CGFloat((i * 173) % 1180), y = 330 + CGFloat((i * 97) % 90); g.line(x, y, x, y - 18, rgb(0x4F8A4B), 3); g.oval(x + wave(t, 4, CGFloat(i) / 9) * 2, y - 22, 15, 15, rgb([0xF28FAD, 0xFFFFFF, 0xF7C948, 0xB78AE0][i % 4])) }
    // 貓：左走到右，中途坐下
    let k = 0.5 * ease(t, 1, 9.5) + 0.5 * ease(t, 14, 23), x = -120 + 1540 * k, y: CGFloat = 680, sit = t > 9.5 && t < 14, w = sit ? 0 : wave(t, 48)
    g.oval(x, y, 150, 16, rgb(0, 0.18)); let c = rgb(0xE59A4C), dk = rgb(0xC47B31)
    if sit {
        g.poly([(x - 46, y), (x - 30, y - 62), (x + 26, y - 92), (x + 44, y - 60), (x + 40, y)], c); g.line(x - 40, y - 6, x - 92 + wave(t, 12) * 8, y - 20, c, 13)
        g.line(x + 34, y - 50, x + 36, y - 6, c, 14)
    } else {
        g.rect(x - 62, y - 78, 124, 44, c, r: 22); for (i, lx) in [x - 46, x - 28, x + 30, x + 48].enumerated() { g.line(lx, y - 42, lx + w * (i % 2 == 0 ? 14 : -14), y - 5, i % 2 == 0 ? dk : c, 13) }
        g.line(x - 58, y - 66, x - 98, y - 112 + wave(t, 12) * 8, c, 12); for i in 0..<3 { g.line(x - 28 + CGFloat(i) * 26, y - 76, x - 28 + CGFloat(i) * 26, y - 58, dk, 6) }
    }
    let hx = x + (sit ? 26 : 76), hy = y - (sit ? 108 : 92); g.poly([(hx - 24, hy - 14), (hx - 20, hy - 42), (hx - 2, hy - 22)], c); g.poly([(hx + 24, hy - 14), (hx + 20, hy - 42), (hx + 2, hy - 22)], c); g.oval(hx, hy, 56, 46, c); g.oval(hx - 6, hy - 2, 6, 9, rgb(0x2B2B2B)); g.oval(hx + 14, hy - 2, 6, 9, rgb(0x2B2B2B)); g.oval(hx + 5, hy + 8, 7, 5, rgb(0xB0554A))
    for (i, c) in ([0xF7C948, 0x8FB8F0] as [UInt32]).enumerated() { let bx = 420 + CGFloat(i) * 260 + wave(t, 2, CGFloat(i) / 3) * 130, by = 400 + wave(t, 3, CGFloat(i) / 2) * 60, f = 6 + abs(wave(t, 72)) * 14; g.oval(bx - f / 2, by, f, 22, rgb(c)); g.oval(bx + f / 2, by, f, 22, rgb(c)); g.line(bx, by - 9, bx, by + 9, rgb(0x3A3A3A), 3) }
}

/// 6 辦公室：同事工作、起身倒咖啡
func office(_ g: CGContext, _ t: CGFloat) {
    g.gradient(0, 470, rgb(0xE9E4DA), rgb(0xF4F0E8)); g.gradient(470, 720, rgb(0x9FA8B0), rgb(0x87919A))
    g.rect(70, 70, 460, 250, rgb(0xFFFFFF)); g.gradient(0, 0.1, rgb(0), rgb(0)); g.rect(82, 82, 436, 226, rgb(0xA8D2EA))
    for (x, w, h, c) in [(90, 80, 110, 0x7E9BB0), (165, 60, 160, 0x6C8BA2), (230, 95, 90, 0x8CA7BA), (330, 60, 140, 0x7391A8), (395, 115, 105, 0x86A2B6)] as [(CGFloat, CGFloat, CGFloat, UInt32)] { g.rect(x, 308 - h, w, h, rgb(c)) }
    let cx = 120 + 340 * (0.5 + 0.5 * wave(t, 1)); g.oval(cx, 120, 90, 24, rgb(0xFFFFFF, 0.85)); g.oval(cx + 28, 112, 60, 24, rgb(0xFFFFFF, 0.85)); g.rect(296, 82, 8, 226, rgb(0xFFFFFF)); g.rect(82, 190, 436, 8, rgb(0xFFFFFF))
    // 時鐘
    g.oval(640, 130, 92, 92, rgb(0x3E4A52)); g.oval(640, 130, 78, 78, rgb(0xFFFFFF)); let sa = 2 * CGFloat.pi * t / 24 - .pi / 2; g.line(640, 130, 640 - 14, 112, rgb(0x3E4A52), 5); g.line(640, 130, 640 + 25, 130 - 14, rgb(0x3E4A52), 4); g.line(640, 130, 640 + cos(sa) * 32, 130 + sin(sa) * 32, rgb(0xD64545), 2)
    // 書櫃與咖啡機
    g.rect(1010, 90, 220, 390, rgb(0x9A6B43)); for l in 0..<3 { let y = 105 + CGFloat(l) * 92; g.rect(1022, y, 196, 80, rgb(0x7D5535)); for b in 0..<9 { let h = 48 + CGFloat((b * 7 + l * 5) % 5) * 6; g.rect(1028 + CGFloat(b) * 21, y + 80 - h, 17, h, rgb([0xD9694F, 0x4F8FBF, 0xE8C15A, 0x6FAE7B, 0x8D78B8][(b + l) % 5]), r: 2) } }
    g.rect(1022, 385, 196, 90, rgb(0x7D5535)); g.rect(1070, 394, 70, 80, rgb(0x2F3439), r: 6); g.oval(1105, 412, 12, 12, rgb(0x59D98E)); g.rect(1092, 446, 26, 22, rgb(0xFFFFFF), r: 3)
    // 倒咖啡的人
    let go = ease(t, 6, 10.5), back = ease(t, 14, 18.5), seated = t < 6 || t > 18.5
    if !seated { let k = go - back; person(g, 720 + 330 * k, 560 + 25 * k, 290, t, shirt: 0x3F9C8F, pants: 0x39424E, walking: t < 10.5 || t > 14) }
    func desk(_ x: CGFloat, _ shirt: UInt32, _ present: Bool, _ n: Int) {
        g.rect(x + 40, 420, 90, 130, rgb(0x3A4650), r: 16)
        if present { g.rect(x + 45, 420, 80, 110, rgb(shirt), r: 24); let bob = wave(t, 8, CGFloat(n) / 2) * 2; g.oval(x + 85, 386 + bob, 56, 62, rgb(0xE8B995)); g.oval(x + 85, 366 + bob, 60, 40, rgb(n == 0 ? 0x4A3327 : 0x2B2B2B)); g.oval(x + 85, 392 + bob, 50, 46, rgb(0xE8B995)); g.line(x + 55, 462, x + 95 + wave(t, 72) * 3, 512, rgb(shirt), 18); g.line(x + 115, 462, x + 135 - wave(t, 60) * 3, 512, rgb(shirt), 18) }
        g.rect(x - 60, 520, 330, 18, rgb(0xC79A63), r: 5); g.rect(x - 46, 538, 14, 130, rgb(0x8E6B42)); g.rect(x + 242, 538, 14, 130, rgb(0x8E6B42)); g.rect(x + 160, 538, 70, 100, rgb(0xB98650), r: 4)
        g.rect(x + 185, 506, 40, 14, rgb(0x59626A), r: 3); g.rect(x + 200, 480, 10, 30, rgb(0x59626A)); g.poly([(x + 150, 400), (x + 262, 388), (x + 262, 486), (x + 150, 484)], rgb(0x2F3439))
        g.poly([(x + 156, 407), (x + 256, 396), (x + 256, 479), (x + 156, 478)], rgb(0x20506B)); for i in 0..<5 { let h = 18 + (wave(t, 2 + i % 3, CGFloat(i + n) / 5) + 1) * 18; g.rect(x + 166 + CGFloat(i) * 17, 472 - h, 11, h, rgb(0x6FD0C0)) }
        g.rect(x - 30, 494, 24, 26, rgb(0xE07A5F), r: 4)
    }
    desk(150, 0x5B7DB1, true, 0); desk(600, 0x3F9C8F, seated, 1)
    let px: CGFloat = 520; g.rect(px - 26, 610, 52, 66, rgb(0xF2EFE8), r: 8); for i in 0..<9 { let an = -CGFloat.pi * (0.1 + 0.8 * CGFloat(i) / 8); g.line(px, 612, px + cos(an) * 74, 610 + sin(an) * (112 + wave(t, 3, CGFloat(i) / 9) * 3), rgb(i % 2 == 0 ? 0x3F8A55 : 0x5DAA70), 12) }
}

let scenes: [(CGContext, CGFloat) -> Void] = [entrance, parking, hallway, warehouse, garden, office]

func render(_ n: Int, _ frame: Int, into g: CGContext) {
    g.saveGState(); g.translateBy(x: 0, y: CGFloat(g.height)); g.scaleBy(x: CGFloat(g.width) / W, y: -CGFloat(g.height) / H)
    g.setAllowsAntialiasing(true); scenes[n](g, CGFloat(frame) / CGFloat(fps))
    g.rect(W - 226, 18, 208, 40, rgb(0x000000, 0.45), r: 8); g.text("模擬畫面 DEMO", W - 212, 46, 23, rgb(0xFFFFFF))   // 清楚標示不是真的監視畫面
    g.restoreGState()
}

// MARK: - 編碼

func annexB(_ sb: CMSampleBuffer) -> (Data, Bool) {
    let at = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: false) as? [[CFString: Any]]
    let key = !((at?.first?[kCMSampleAttachmentKey_NotSync] as? Bool) ?? false)
    var out = Data(); let sc = Data([0, 0, 0, 1])
    if key, let f = CMSampleBufferGetFormatDescription(sb) {
        for i in 0..<2 { var p: UnsafePointer<UInt8>?; var n = 0; CMVideoFormatDescriptionGetH264ParameterSetAtIndex(f, parameterSetIndex: i, parameterSetPointerOut: &p, parameterSetSizeOut: &n, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil); if let p { out += sc; out.append(p, count: n) } }
    }
    let bb = CMSampleBufferGetDataBuffer(sb)!; var d = Data(count: CMBlockBufferGetDataLength(bb))
    let n = d.count; d.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(bb, atOffset: 0, dataLength: n, destination: $0.baseAddress!) }
    var i = 0
    while i + 4 <= d.count { let l = d[i..<(i + 4)].reduce(0) { $0 << 8 | Int($1) }; i += 4; if d[i] & 0x1F != 6 { out += sc; out += d[i..<(i + l)] }; i += l }   // 略過 SEI
    return (out, key)
}

func encode(_ n: Int, _ w: Int, _ h: Int, _ bitrate: Int, to url: URL) {
    var s: VTCompressionSession?
    VTCompressionSessionCreate(allocator: nil, width: Int32(w), height: Int32(h), codecType: kCMVideoCodecType_H264, encoderSpecification: nil, imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &s)
    for (k, v) in [(kVTCompressionPropertyKey_AllowFrameReordering, kCFBooleanFalse), (kVTCompressionPropertyKey_MaxKeyFrameInterval, fps as CFNumber), (kVTCompressionPropertyKey_ExpectedFrameRate, fps as CFNumber), (kVTCompressionPropertyKey_AverageBitRate, bitrate as CFNumber), (kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_H264_Main_AutoLevel)] as [(CFString, CFTypeRef?)] { VTSessionSetProperty(s!, key: k, value: v) }
    var out = Data(), keys = 0
    for i in 0..<frameCount {
        var pb: CVPixelBuffer?; CVPixelBufferCreate(nil, w, h, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &pb)
        CVPixelBufferLockBaseAddress(pb!, [])
        let g = CGContext(data: CVPixelBufferGetBaseAddress(pb!), width: w, height: h, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pb!), space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        render(n, i, into: g); CVPixelBufferUnlockBaseAddress(pb!, [])
        var r: (Data, Bool)?
        VTCompressionSessionEncodeFrame(s!, imageBuffer: pb!, presentationTimeStamp: CMTime(value: Int64(i), timescale: Int32(fps)), duration: .invalid, frameProperties: i % fps == 0 ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil, infoFlagsOut: nil) { _, _, sb in if let sb { r = annexB(sb) } }
        VTCompressionSessionCompleteFrames(s!, untilPresentationTimeStamp: .invalid)
        guard let (d, key) = r else { fatalError("第 \(i) 幀編碼失敗") }
        precondition(key == (i % fps == 0), "關鍵幀位置不對"); if key { keys += 1 }
        withUnsafeBytes(of: UInt32(d.count).littleEndian) { out.append(contentsOf: $0) }; out.append(key ? 1 : 0); out += d
    }
    try! out.write(to: url); print("\(url.lastPathComponent)：\(frameCount) 幀、\(keys) 關鍵幀、\(out.count / 1024) KB")
}

let dir = URL(fileURLWithPath: CommandLine.arguments[1]); try! FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
if CommandLine.arguments.contains("--png") {
    // 檢查用：每個場景取三個時間點排成一張圖
    let g = CGContext(data: nil, width: 1920, height: 6 * 360, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    for n in 0..<6 { for (c, f) in [60, 160, 270].enumerated() {
        let k = CGContext(data: nil, width: 640, height: 360, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        render(n, f, into: k); g.draw(k.makeImage()!, in: CGRect(x: c * 640, y: (5 - n) * 360, width: 640, height: 360)) } }
    try! NSBitmapImageRep(cgImage: g.makeImage()!).representation(using: .png, properties: [:])!.write(to: dir.appending(path: "preview.png"))
} else {
    DispatchQueue.concurrentPerform(iterations: 6) { n in
        encode(n, 1280, 720, 900_000, to: dir.appending(path: "ch\(n + 1)-main.dat")); encode(n, 640, 360, 260_000, to: dir.appending(path: "ch\(n + 1)-sub.dat"))
    }
}
