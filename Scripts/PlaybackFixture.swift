// Build a silent, original H.264 test clip for local playback diagnostics.
// xcrun swift Scripts/PlaybackFixture.swift /tmp/Dusk.mp4
import AVFoundation
import CoreGraphics
import Foundation

guard CommandLine.arguments.count > 1 else { throw CocoaError(.fileWriteInvalidFileName) }
let night = CommandLine.arguments.contains("--night")
let destination = URL(fileURLWithPath: CommandLine.arguments[1])
guard !FileManager.default.fileExists(atPath: destination.path) else { throw CocoaError(.fileWriteFileExists) }
let temporary = destination.deletingLastPathComponent().appendingPathComponent(".\(UUID()).partial.mp4")
defer { try? FileManager.default.removeItem(at: temporary) }
let writer = try AVAssetWriter(outputURL: temporary, fileType: .mp4)
let (w, h) =
    CommandLine.arguments.contains("--360p")
    ? (640, 360)
    : CommandLine.arguments.contains("--480p") ? (854, 480) : (1280, 720)
let fps: Int32 = 24
let input = AVAssetWriterInput(
    mediaType: .video,
    outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: w, AVVideoHeightKey: h,
        AVVideoCompressionPropertiesKey: [
            AVVideoAverageBitRateKey: night ? 1_360_000 : 450_000, AVVideoMaxKeyFrameIntervalKey: 48,
        ],
    ])
guard writer.canAdd(input) else { throw CocoaError(.fileWriteUnknown) }
let attributes = CVPixelBufferCreationAttributes(
    pixelFormatType: CVPixelFormatType(rawValue: kCVPixelFormatType_32BGRA),
    size: .init(width: w, height: h), compatibility: [.cgBitmapContext, .cgImage])
let receiver = writer.inputPixelBufferReceiver(for: input, pixelBufferAttributes: attributes)
writer.shouldOptimizeForNetworkUse = true
try writer.start()
writer.startSession(atSourceTime: .zero)
guard let pool = receiver.pixelBufferPool else { throw CocoaError(.fileWriteUnknown) }
let space = CGColorSpaceCreateDeviceRGB()
func color(_ hex: Int, _ alpha: Double = 1) -> CGColor {
    .init(
        red: Double(hex >> 16) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255,
        alpha: alpha)
}

func draw(_ c: CGContext, _ t: Double) {
    let x0 = 785.0 - t * 0.65, y0 = 332.0 + 18 * sin(t * 0.06)
    func sky(_ colors: [Int], _ start: Double, _ end: Double) {
        let gradient = CGGradient(colorsSpace: space, colors: colors.map { color($0) } as CFArray, locations: nil)!
        c.drawLinearGradient(gradient, start: CGPoint(x: 0, y: start), end: CGPoint(x: 0, y: end), options: [])
    }
    func disc(_ x: Double, _ y: Double, _ radius: Double, _ col: CGColor) {
        c.setFillColor(col)
        c.fillEllipse(in: CGRect(x: x - radius, y: y - radius, width: radius * 2, height: radius * 2))
    }
    sky([0x122450, 0x36588B, 0x9373A3, 0xF89889, 0xFFD699], 720, 230)
    for i in 0..<110 {
        let j = Double(i)
        let x = 640 + 636 * sin(j * 537.631)
        let y = 475 + 240 * abs(cos(j * 67.72))
        disc(x, y, i % 9 == 0 ? 1.5 : 0.9, color(0xffffff, (y - 475) / 360 * (0.65 + 0.35 * sin(t * 1.7 + j))))
    }
    let glow = CGGradient(
        colorsSpace: space, colors: [color(0xffdf94, 0.84), color(0xffbe6d, 0.18), color(0xffbe64, 0)] as CFArray,
        locations: nil)!
    let center = CGPoint(x: x0, y: y0)
    c.drawRadialGradient(glow, startCenter: center, startRadius: 2, endCenter: center, endRadius: 305, options: [])
    disc(x0, y0, 70, color(0xfff5cd))
    for i in 0..<24 {
        let j = Double(i)
        let x = (sin(j * 41.15) + 1) * 700 - t * Double(i % 3 + 1)
        let y = 310 + (cos(j * 23.35) + 1) * 104
        c.setFillColor(color(0xffcbb7, 0.1 + 0.18 * abs(sin(j * 5))))
        c.fillEllipse(in: CGRect(x: x - 105, y: y, width: 210 + 80 * sin(j), height: 1 + 6 * abs(cos(j * 3))))
    }
    func ridge(_ height: Double, _ amp: Double, _ shift: Double, _ drop: Double, _ col: Int) {
        c.beginPath()
        c.move(to: CGPoint(x: 0, y: drop))
        for i in stride(from: 0, through: 1280, by: 4) {
            let u = Double(i) * 0.008 + shift
            let n =
                0.6 * sin(u) + 0.3 * cos(2.4 * u) + 0.1 * sin(u * 8.2) + 0.04 * cos(21 * u) + 0.025 * sin(76 * u)
            c.addLine(to: CGPoint(x: Double(i), y: height + amp * n))
        }
        c.addLine(to: CGPoint(x: 1280, y: drop))
        c.closePath(); c.setFillColor(color(col)); c.fillPath()
    }
    ridge(282, 57, 4.6, 230, 0xa26988)
    ridge(267, 59, 5.18, 230, 0x604f77)
    sky([0xea9991, 0x715589, 0x263d6b, 0x0c274b], 235, 0)
    for i in 0..<265 {
        let j = Double(i)
        let y = 230 * abs(cos(32.61 * j))
        let x = x0 + 62 * sin(j * 726.8 + t * 0.45) * (1 + 0.005 * (230 - y))
        let width = 4 + 50 * pow(sin(j * 56.14 + t * 0.9), 2)
        c.setFillColor(color(0xffdf9d, (y / 290) * (0.70 + 0.3 * cos(t * 1.1 + j))))
        c.fillEllipse(in: CGRect(x: x - width / 2, y: y, width: width, height: 0.4 + 1.9 * abs(sin(8 * j))))
    }
    for i in 0..<150 {
        let j = Double(i)
        let x = 640 + 641 * sin(23.2 * j + t * 0.001), y = 228 * abs(sin(j * 53.12))
        c.setFillColor(color(0xf19ea9, 0.25 + 0.2 * cos(j + t * 1.8)))
        c.fillEllipse(in: CGRect(x: x, y: y, width: 45 + 38 * sin(j * 21 + t), height: 1.6))
    }
    // Two headlands frame the water, with isolated lights near the shoreline.
    func cape(_ points: [(Double, Double)], _ col: Int) {
        c.beginPath()
        for (i, p) in points.enumerated() {
            let pt = CGPoint(x: p.0, y: p.1)
            if i == 0 { c.move(to: pt) } else { c.addLine(to: pt) }
        }
        c.closePath(); c.setFillColor(color(col)); c.fillPath()
    }
    cape([(0, 416), (104, 387), (200, 314), (310, 299), (433, 248), (558, 224), (470, 219), (0, 191)], 0x383961)
    cape([(1280, 385), (1226, 372), (1160, 324), (1080, 287), (1044, 255), (910, 222), (1280, 197)], 0x353962)
    for i in 0..<38 {
        let j = Double(i)
        disc(
            285 + 180 * sin(67 * j), 232 + 4.1 * cos(9 * j), 1.7,
            color(0xffd590, 0.65 + 0.33 * sin(j * 150 + t * 0.6)))
    }
    cape(
        [(0, 303), (93, 226), (136, 222), (350, 144), (384, 121), (423, 116), (535, 53), (670, 0), (0, 0)], 0x101d3a
    )
    cape(
        [(1280, 257), (1190, 201), (1090, 179), (1016, 125), (1130, 101), (930, 32), (873, 0), (1280, 0)], 0x0e1c37)
    for i in 0..<67 {
        let j = Double(i), x = 226 + 220 * sin(j * 54.858)
        let y = 217 - x * 0.36, sz = (0.45 + abs(sin(j * 3.197))) * (145 - x * 0.29)
        for k in 0..<5 {
            let z = Double(k), dx = sz * (0.2 - z * 0.023), a = y + sz * z * 0.16
            cape([(x - dx, a), (x, a + sz * 0.48), (x + dx, a)], 0x101d3a)
        }
    }
    for i in 0..<6 {
        let j = Double(i), x = 160 + 21 * t - j * 33, y = 430 + j * 13 + 17 * cos(0.14 * t + j * 0.5)
        let v = 4 * sin(5 * t + j)
        c.setStrokeColor(color(0x27304d)); c.setLineWidth(1.8)
        c.move(to: CGPoint(x: x - 10, y: y + v));
        c.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: x - 3, y: y + v + 2))
        c.addQuadCurve(to: CGPoint(x: x + 9, y: y + v), control: CGPoint(x: x + 4, y: y + v + 3)); c.strokePath()
    }
}

// A second, separate landscape for two-episode import and handoff tests.
// All positions use the same 1280 x 720 world coordinates as the sunset.
func drawNight(_ c: CGContext, _ t: Double) {
    func path(_ points: [(Double, Double)], _ fill: Int, _ alpha: Double = 1) {
        c.beginPath()
        for (i, p) in points.enumerated() {
            let point = CGPoint(x: p.0, y: p.1)
            if i == 0 { c.move(to: point) } else { c.addLine(to: point) }
        }
        c.closePath()
        c.setFillColor(color(fill, alpha))
        c.fillPath()
    }
    func box(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ ink: Int, _ a: Double = 1) {
        c.setFillColor(color(ink, a))
        c.fill(CGRect(x: x, y: y, width: width, height: height))
    }
    func disc(_ x: Double, _ y: Double, _ r: Double, _ ink: Int, _ a: Double = 1) {
        c.setFillColor(color(ink, a))
        c.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
    }
    func line(_ x: Double, _ y: Double, _ u: Double, _ v: Double, _ width: Double, _ ink: Int, _ a: Double = 1) {
        c.setStrokeColor(color(ink, a))
        c.setLineWidth(width)
        c.beginPath()
        c.move(to: CGPoint(x: x, y: y))
        c.addLine(to: CGPoint(x: u, y: v))
        c.strokePath()
    }
    let rgb = CGColorSpaceCreateDeviceRGB()
    func glow(_ x: Double, _ y: Double, _ r: Double, _ ink: Int, _ a: Double) {
        let p = CGPoint(x: x, y: y)
        guard
            let g = CGGradient(
                colorsSpace: rgb, colors: [color(ink, a), color(ink, a * 0.22), color(ink, 0)] as CFArray,
                locations: nil)
        else { return }
        c.drawRadialGradient(g, startCenter: p, startRadius: 0, endCenter: p, endRadius: r, options: [])
    }
    func wash(_ shades: [Int], _ y: Double, _ end: Double) {
        guard let g = CGGradient(colorsSpace: rgb, colors: shades.map { color($0) } as CFArray, locations: nil)
        else { return }
        c.drawLinearGradient(g, start: CGPoint(x: 0, y: y), end: CGPoint(x: 0, y: end), options: [])
    }
    let moon = 474 + 0.18 * t
    wash([0x0e1039, 0x21306a, 0x255889, 0x32959b, 0xb2e0bb], 720, 264)
    glow(moon, 531, 357, 0x54e8f1, 0.43)
    // The sky moves much less than the foreground.
    for n in 1...270 {
        let i = Double(n)
        let x = 640 + 657 * sin(i * 54.289) + t * 0.19
        let y = 390 + 330 * abs(sin(i * 19.173))
        let a = (0.42 + 0.25 * sin(2 * i + t * 1.4)) * min(1, (y - 390) / 80)
        let r = n % 9 == 0 ? 1.4 : 0.76
        disc(x, y, r, 0xf3fffc, a)
        if n % 21 == 0 {
            line(x - 3, y, x + 3, y, 0.8, 0xd3fffe, a)
            line(x, y - 4, x, y + 4, 0.8, 0xd3fffe, a)
        }
    }
    for start in [3.1, 27.8] {
        let u = (t - start) / 1.24
        if u > 0 && u < 1 {
            let x = (start < 5 ? 1102.0 : 693.0) - 422 * u
            let y = 705 - 155 * u
            let a = sin(u * Double.pi)
            for i in 0..<24 {
                let d = Double(i) * 4.5
                line(
                    x + d, y + d * 0.367, x + d + 4.8, y + (d + 4.8) * 0.367, 1.5, 0xe6faff,
                    a * (1 - Double(i) / 24))
            }
            glow(x, y, 12, 0xe5fffe, a)
        }
    }
    glow(moon, 531, 118, 0xa7f8ff, 0.65)
    disc(moon, 531, 47, 0xf3ffe7)
    for (x, y, r) in [(-15.0, 18.0, 9.0), (-26, 5, 6), (22, -17, 10), (34, -8, 4), (8, -32, 5), (-7, -12, 4)] {
        disc(moon + x, 531 + y, r, 0xb5ebe4, 0.32)
    }
    for i in 0..<31 {
        let j = Double(i)
        let x = 640 + 754 * sin(j * 44.39) - t * (0.31 + Double(i % 3) * 0.42)
        let y = 364 + 158 * abs(sin(j * 34.228))
        let width = 60 + 191 * abs(sin(j * 1.7))
        path(
            [(x - width, y), (x - 21, y + 6), (x + width * 0.7, y + 1), (x + width, y - 1), (x - 48, y - 1.5)],
            0xb3fff5, 0.06 + 0.1 * abs(cos(j * 3.4)))
    }
    func ridge(_ center: Double, _ high: Double, _ phase: Double, _ col: Int, _ travel: Double) {
        var points = [(0.0, 255.0)]
        for i in stride(from: 0, through: 1284, by: 4) {
            let x = Double(i)
            let v = (x + travel * t) * 0.008 + phase
            let y =
                center + high
                * (0.57 * sin(v) + 0.35 * cos(2.21 * v) + 0.122 * cos(6.1 * v) + 0.04 * sin(18.1 * v) + 0.019
                    * cos(42.3 * v))
            points.append((x, y))
        }
        points.append((1284, 255))
        path(points, col)
    }
    ridge(355, 85, 0.4, 0x43889c, 0.28)
    ridge(333, 92, 1.1, 0x236286, 0.68)
    ridge(306, 58, 1.5, 0x164469, 0.91)
    // Tiny houses on the far shore.
    for i in 0..<72 {
        let j = Double(i)
        let x = 880 + 282 * sin(j * 87.541) - 0.86 * t
        let y = 273 + 14 * abs(sin(x * 0.013)) + 14 * abs(sin(j * 10.9))
        let w = 4 + 3 * abs(sin(j * 5))
        box(x - w, 265, w * 2, y - 265, 0x193752)
        path([(x - w - 2, y), (x, y + 6), (x + w + 2, y)], 0x152e4c)
        if i % 3 != 0 { box(x - 2, y - 5, 2.4, 3.4, 0xffc574, 0.9) }
    }
    wash([0x569ca7, 0x266586, 0x183d6e, 0x0d1938], 267, 0)
    for i in 0..<290 {
        let j = Double(i)
        let y = 264 * abs(cos(j * 48.91))
        let x = moon + (50 + (266 - y) * 0.54) * sin(j * 84.6 + t * 0.28)
        let a = (y / 264) * (0.35 + 0.33 * cos(j * 0.85 + t * 1.23))
        box(x, y, 3 + 33 * abs(sin(j * 8.2 + t * 0.53)), 0.5 + 1.2 * abs(sin(j)), 0xbcfff4, a)
        if i % 2 == 0 {
            box(675 + 362 * abs(sin(j * 49.23 + 0.05 * t)), y, 14, 1.2, 0xffce7a, a * 0.7)
        }
    }
    for i in 0..<254 {
        let j = Double(i)
        let x = 620 + 675 * sin(31.6 * j + 0.004 * t)
        let y = 262 * abs(sin(j * 97.26))
        box(x, y, 34 + 28 * sin(j * 63 + t), 1.3, 0x70cbd1, 0.21 + 0.19 * cos(j + t))
    }
    // The train crosses an old railway viaduct. The reflection moves with it.
    let front = -224 + t * 57
    for n in 0..<106 {
        let j = Double(n)
        let y = 42 + 102 * abs(sin(j * 24.98))
        let x = front - 215 + 203 * sin(j * 3.68) + 6 * sin(4 * t + j)
        let a = 0.17 + 0.16 * cos(j * 78 + t * 3)
        box(x - 10, y, 29, 1.4, 0xffbf76, a)
    }
    for i in 0..<9 {
        let x = Double(i) * 172 - 3
        path([(x - 12, 180), (x - 8, 170), (x - 7, 87), (x + 8, 87), (x + 9, 170), (x + 13, 180)], 0x091d39)
        path([(x + 2, 170), (x + 5, 87), (x + 8, 87), (x + 9, 170)], 0x295276)
        box(x - 12, 79, 25, 10, 0x081730)
        box(x - 8, 0, 17, 79, 0x091d39, 0.42)
        for j in 0...7 {
            let u = Double(j)
            box(x - 18 + 4 * sin(u + t), 73 - u * 5, 26 + 10 * cos(u), 1.4, 0x4285a8, 0.63)
        }
        line(x, 121, x + 77, 182, 4, 0x0d213c)
        line(x, 121, x - 75, 182, 4, 0x0d213c)
        for i in 0...8 {
            let p = x + Double(i) * 20
            line(p, 183, p + 10, 201, 1.7, 0x0a1937)
            line(p + 20, 183, p + 10, 201, 1.7, 0x0a1937)
        }
    }
    box(0, 179, 1280, 6, 0x0b1f3b)
    box(0, 200, 1280, 9, 0x07172d)
    box(0, 208, 1280, 1.8, 0x7aabd0)
    for i in 0..<6 {
        let x = 35 + Double(i) * 261
        box(x, 209, 4, 101, 0x101832)
        box(x - 2, 298, 31, 2.3, 0x11192f)
        line(x, 284, x + 21, 298, 2.4, 0x111931)
        c.beginPath()
        c.move(to: CGPoint(x: x - 259, y: 304))
        c.addQuadCurve(to: CGPoint(x: x + 3, y: 304), control: CGPoint(x: x - 128, y: 285))
        c.setStrokeColor(color(0x172749))
        c.setLineWidth(1.1)
        c.strokePath()
    }
    line(0, 282, 1280, 282, 1.3, 0x162447)
    for i in 0..<3 {
        let end = front - Double(i) * 163
        let left = end - 158
        if end < -12 || left > 1292 { continue }
        if i > 0 { box(end, 216, 6, 43, 0x070f24) }
        for x in [left + 24, left + 124] {
            disc(x, 214, 5.2, 0x08162d)
            disc(x + 10, 214, 5.2, 0x08162d)
            box(x - 6, 210, 22, 6, 0x101933)
        }
        box(left + 20, 267, 32, 4.8, 0x173656)
        if i == 1 {
            path([(left + 64, 270), (left + 78, 282), (left + 95, 270)], 0x141d34)
            path([(left + 68, 270), (left + 78, 279), (left + 90, 270)], 0x326989)
        }
        path(
            [(left, 216), (left, 260), (left + 6, 267), (end - 11, 267), (end - 3, 262), (end, 246), (end, 216)],
            0x223d5e)
        box(left, 218, 158, 9, 0x9d3c3a)
        box(left, 224, 158, 3, 0xfb975b)
        box(left + 6, 264, 141, 3, 0x82b3bf)
        box(left + 1, 228, 156, 3, 0x345777)
        for w in 0..<8 {
            let x = left + 7 + Double(w) * 18.7
            let lit = !((w == 3 && i == 0) || (i == 2 && w == 7))
            box(x - 1, 233, 16, 24, 0x0e2034)
            box(x, 235, 14, 20, lit ? 0xffc275 : 0x496884)
            if lit {
                box(x, 248, 14, 6.5, 0xffefb7)
                if w % 3 == 0 {
                    disc(x + 6, 240, 3.1, 0x6d4144)
                    box(x + 2, 235, 8, 4, 0x6d4144)
                }
            }
            if w == 1 || w == 6 {
                box(x + 6.1, 231, 1, 27, 0x20385b)
                box(x - 2, 221, 1, 38, 0x112945)
                box(x + 15, 221, 1, 38, 0x112945)
            }
            box(x, 247, 14, 1, 0x6e4651, 0.73)
        }
        if i == 0 {
            disc(end - 2, 228, 3.2, 0xfffbd3)
            glow(end, 228, 32, 0xffcf7c, 0.83)
        } else if i == 2 {
            disc(left + 2, 228, 2.7, 0xff423d)
            glow(left + 1, 228, 18, 0xff4c3d, 0.8)
        }
    }
    box(0, 215, 1280, 2, 0x1c2f49)
    for i in 0..<72 { box(Double(i) * 18, 206, 1.5, 9, 0x0a1d36) }
    // Foreground firs form a silhouette on the near bank.
    for side in 0...1 {
        c.saveGState()
        if side == 1 { c.translateBy(x: 1280, y: 0); c.scaleBy(x: -1, y: 1) }
        let edge = side == 0 ? 380.0 : 314
        path([(0, 314), (69, 209), (118, 107), (216, 72), (edge, 0), (0, 0)], 0x08152c)
        for n in 0..<32 {
            let j = Double(n + side * 46)
            let x = -28 + Double(n) * 8.2
            let base = max(0, 173 - x * 0.72)
            let h = (0.21 + 0.88 * abs(cos(j * 86.33))) * max(25, 309 - x * 1.31)
            let fill = n % 2 == 0 ? 0x081329 : 0x070f22
            box(x - h * 0.011, base, h * 0.024, h * 0.94, fill)
            for k in 0..<8 {
                let y = base + Double(k) * 0.105 * h
                let w = h * (0.165 - Double(k) * 0.017)
                path(
                    [
                        (x - w, y), (x - w * 0.4, y + h * 0.062), (x, y + h * 0.258), (x + w * 0.61, y + h * 0.072),
                        (x + w, y + 1),
                    ], fill)
            }
        }
        c.restoreGState()
    }
    for i in 0..<25 {
        let j = Double(i)
        let x = 640 + 609 * sin(739 * j) + 12 * cos(j + t * 0.7)
        let y = 24 + 91 * abs(sin(j * 33.283)) + 14 * cos(t * 0.4 + j * 4.7)
        let a = pow(max(0, sin(j * 54.74 + t * 0.92)), 3)
        if a > 0.06 {
            glow(x, y, 12, 0xf2db7e, a * 0.6)
            disc(x, y, 1.65, 0xffef99, a)
        }
    }
}

for frame in 0..<(Int(fps) * 40) {
    var inputBuffer = try pool.makeMutablePixelBuffer()
    try inputBuffer.accessUnsafeMutableRawPlaneBytes { planes in
        guard let plane = planes.first, let pointer = plane.bytes.baseAddress,
            let ctx = CGContext(
                data: pointer, width: w, height: h, bitsPerComponent: 8, bytesPerRow: plane.properties.bytesPerRow,
                space: space,
                bitmapInfo: CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.premultipliedFirst.rawValue)
        else {
            throw CocoaError(.fileWriteUnknown)
        }
        ctx.scaleBy(x: CGFloat(w) / 1280, y: CGFloat(h) / 720)
        if night { drawNight(ctx, Double(frame) / Double(fps)) } else { draw(ctx, Double(frame) / Double(fps)) }
    }
    let pixel = CVReadOnlyPixelBuffer(inputBuffer)
    let timestamp = CMTime(value: Int64(frame), timescale: fps)
    let deadline = ContinuousClock.now.advanced(by: .seconds(25))
    while try !receiver.appendImmediately(pixel, with: timestamp) {
        guard writer.status == .writing else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        guard ContinuousClock.now < deadline else {
            writer.cancelWriting()
            throw URLError(.timedOut)
        }
        Thread.sleep(forTimeInterval: 0.003)
    }
    if (frame + 1) % 240 == 0 {
        FileHandle.standardError.write(Data("Encoded \(frame+1) of \(Int(fps)*40) frames\n".utf8))
    }
}
receiver.finish()
let finished = DispatchSemaphore(value: 0)
writer.finishWriting { finished.signal() }
guard finished.wait(timeout: .now() + 30) == .success else {
    throw URLError(.timedOut)
}
guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
try FileManager.default.moveItem(at: temporary, to: destination)
print("Created \(destination.lastPathComponent)")
