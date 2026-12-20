// Regenerate with macOS Command Line Tools. From this directory run
// swift Generate.swift <temporary build directory>
import AppKit

typealias P = CGPoint
typealias R = CGRect
typealias Path = CGMutablePath
let rgb = CGColorSpace(name: CGColorSpace.sRGB)!
let files = FileManager.default
let output = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let temp = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let iconset = temp.appendingPathComponent("AppIcon.iconset")
try files.createDirectory(at: iconset, withIntermediateDirectories: true)

func color(_ hex: Int, _ opacity: CGFloat = 1) -> CGColor {
    let values = [16, 8, 0].map { CGFloat(hex >> $0 & 255) / 255 }
    return CGColor(colorSpace: rgb, components: values + [opacity])!
}

func draw(_ url: URL, _ w: Int, _ h: Int, _ scale: CGFloat, _ body: (CGContext) -> Void) throws {
    let bitmap = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                           space: rgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    bitmap.translateBy(x: 0, y: CGFloat(h))
    bitmap.scaleBy(x: scale, y: -scale)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: true)
    body(bitmap)
    NSGraphicsContext.restoreGraphicsState()
    let result = NSBitmapImageRep(cgImage: bitmap.makeImage()!)
    try result.representation(using: .png, properties: [:])!.write(to: url)
}

extension CGContext {
    func inside(_ path: CGPath, _ body: () -> Void) {
        saveGState()
        addPath(path)
        clip()
        body()
        restoreGState()
    }

    func fill(_ path: CGPath, _ c: CGColor) {
        setFillColor(c)
        addPath(path)
        fillPath()
    }

    func shade(_ colors: [CGColor], _ start: P, _ end: P) {
        let gradient = CGGradient(colorsSpace: rgb, colors: colors as CFArray, locations: nil)!
        drawLinearGradient(gradient, start: start, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    func glow(_ c: Int, _ a: CGFloat, _ p: P, _ radius: CGFloat) {
        let colors = [color(c, a), color(c, a * 0.4), color(c, 0)]
        let gradient = CGGradient(colorsSpace: rgb, colors: colors as CFArray, locations: nil)!
        drawRadialGradient(gradient, startCenter: p, startRadius: 0, endCenter: p, endRadius: radius, options: [])
    }

    func shadow(_ hue: Int, _ opacity: CGFloat, _ vertical: CGFloat, _ radius: CGFloat, _ body: () -> Void) {
        let pixel = abs(ctm.a)
        saveGState()
        setShadow(offset: CGSize(width: 0, height: -vertical * pixel),
                  blur: radius * pixel, color: color(hue, opacity))
        body()
        restoreGState()
    }
}

func outline(_ inset: CGFloat) -> CGPath {
    let path = Path()
    path.move(to: P(x: 100, y: 512))
    for quadrant in 0..<4 {
        let transform = CGAffineTransform(translationX: 512, y: 512).rotated(by: CGFloat(quadrant) * .pi / 2)
        func point(_ x: CGFloat, _ y: CGFloat) -> P {
            let factor = (412 - inset) / 412
            return P(x: (x - 512) * factor, y: (y - 512) * factor).applying(transform)
        }
        // The tangent eases into each corner from a straight section.
        path.addLine(to: point(100, 392))
        path.addCurve(to: point(159, 159), control1: point(100, 278), control2: point(107, 211))
        path.addCurve(to: point(392, 100), control1: point(211, 107), control2: point(278, 100))
        path.addLine(to: point(512, 100))
    }
    path.closeSubpath()
    return path
}

func curve(_ p: P, _ a: P, _ b: P, _ q: P) -> Path {
    let path = Path()
    path.move(to: p)
    path.addCurve(to: q, control1: a, control2: b)
    return path
}

func segment(_ a: P, _ b: P, _ width: CGFloat) -> CGPath {
    let path = Path()
    path.move(to: a)
    path.addLine(to: b)
    return stroke(path, width)
}

func stroke(_ p: CGPath, _ width: CGFloat) -> CGPath {
    p.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 10)
}

func icon(_ ctx: CGContext) {
    let small = abs(ctx.ctm.a) <= 1 / 32
    let shape = outline(0)
    ctx.shadow(0x001431, 0.25, 15, 31) {
        ctx.fill(shape, color(0x027ACE))
    }
    ctx.inside(shape) {
        ctx.shade([color(0x20DBBE), color(0x05A6D6), color(0x0866DF), color(0x2441B7)],
                  P(x: 710, y: 117), P(x: 378, y: 947))
        ctx.glow(0x9EFFF8, 0.58, P(x: 266, y: 96), 557)
        ctx.glow(0x00F4C7, 0.36, P(x: 940, y: 275), 528)
        ctx.glow(0x1553DC, 0.45, P(x: 180, y: 602), 480)
        let ocean = curve(P(x: 80, y: 708), P(x: 366, y: 610), P(x: 571, y: 954), P(x: 945, y: 586))
        ocean.addLine(to: P(x: 945, y: 942))
        ocean.addLine(to: P(x: 80, y: 942))
        ctx.inside(ocean) {
            ctx.shade([color(0x71FCFF, 0.48), color(0x56EFFF, 0.07)],
                      P(x: 861, y: 678), P(x: 600, y: 901))
        }
        let tide = curve(P(x: 60, y: 809), P(x: 380, y: 933), P(x: 655, y: 585), P(x: 950, y: 741))
        tide.addLine(to: P(x: 950, y: 954))
        tide.addLine(to: P(x: 60, y: 954))
        ctx.inside(tide) {
            ctx.shade([color(0xA6F8FF, 0.35), color(0x7EADFF, 0.03)],
                      P(x: 180, y: 740), P(x: 226, y: 949))
        }
        ctx.addPath(outline(2))
        ctx.setLineWidth(5)
        ctx.setStrokeColor(color(0x06245D, 0.16))
        ctx.strokePath()
        ctx.addPath(outline(5))
        ctx.setLineWidth(10)
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        ctx.shade([color(0xFFFFFF, 0.6), color(0xFFFFFF, 0.03), color(0x0B2D94, 0.22)],
                  P(x: 512, y: 100), P(x: 512, y: 924))
    }

    // Two connection points share a suspended span.
    let white = color(0xFFFFFF)
    let bridge = Path()
    for x: CGFloat in [345, 679] {
        bridge.addPath(segment(P(x: x, y: 342), P(x: x, y: 675), small ? 67 : 51))
    }
    let cable = Path()
    cable.move(to: P(x: 211, y: 507))
    cable.addCurve(to: P(x: 345, y: 316), control1: P(x: 273, y: 478), control2: P(x: 325, y: 396))
    cable.addCurve(to: P(x: 679, y: 316), control1: P(x: 427, y: 537), control2: P(x: 597, y: 537))
    cable.addCurve(to: P(x: 813, y: 507), control1: P(x: 699, y: 396), control2: P(x: 751, y: 478))
    bridge.addPath(stroke(cable, small ? 55 : 39))
    bridge.addPath(segment(P(x: 215, y: 589), P(x: 809, y: 589), small ? 65 : 53))
    if !small {
        for x: CGFloat in [445, 579] {
            bridge.addPath(segment(P(x: x, y: 463), P(x: x, y: 588), 24))
        }
    }
    ctx.shadow(0x032A7F, 0.37, 10, 16) {
        ctx.fill(bridge, white)
    }
    ctx.inside(bridge) {
        ctx.shade([white, color(0xDEF9FF), white, color(0xCBEFFF)],
                  P(x: 500, y: 360), P(x: 500, y: 698))
    }
    for x: CGFloat in [345, 679] {
        let r: CGFloat = small ? 75 : 64
        let disc = CGPath(ellipseIn: R(x: x - r, y: 318 - r, width: r*2, height: r*2), transform: nil)
        ctx.shadow(0x032C6C, 0.25, 6, 12) {
            ctx.fill(disc, white)
        }
        ctx.inside(disc) {
            ctx.shade([white, color(0xEEFFFF), color(0xBCF5FF)],
                      P(x: x - 28, y: 283), P(x: x + 34, y: 396))
        }
    }
}

func installer(_ ctx: CGContext) {
    ctx.shade([color(0xF9FEFF), color(0xF5FBFD), color(0xE9F9FF)], P(x: 326, y: 0), P(x: 308, y: 380))
    ctx.glow(0x69F0DC, 0.22, P(x: 627, y: 7), 281)
    ctx.glow(0x88D5FF, 0.25, P(x: 3, y: 21), 297)
    let wave = curve(P(x: 0, y: 322), P(x: 185, y: 277), P(x: 358, y: 452), P(x: 640, y: 305))
    wave.addLine(to: P(x: 640, y: 380))
    wave.addLine(to: P(x: 0, y: 380))
    ctx.inside(wave) {
        ctx.shade([color(0x7BCFFF, 0.12), color(0x64E7DD, 0.3)], P(x: 0, y: 325), P(x: 640, y: 380))
    }
    let tide = curve(P(x: 0, y: 351), P(x: 239, y: 443), P(x: 437, y: 256), P(x: 640, y: 340))
    tide.addLine(to: P(x: 640, y: 380))
    tide.addLine(to: P(x: 0, y: 380))
    ctx.inside(tide) {
        ctx.shade([color(0x75B8FF, 0.19), color(0x3BE8DF, 0.11)], P(x: 0, y: 320), P(x: 640, y: 335))
    }
    func centered(_ text: String, _ y: CGFloat, _ size: CGFloat, _ weight: NSFont.Weight, _ hex: Int) {
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        let string = NSAttributedString(string: text, attributes: [
            .font: font,
            .foregroundColor: NSColor(cgColor: color(hex))!
        ])
        string.draw(at: P(x: ((640 - string.size().width) / 2).rounded(), y: y))
    }
    centered("安装消息桥", 41, 26, .semibold, 0x153955)
    centered("将左侧应用拖到右侧「应用程序」", 87, 14, .regular, 0x476782)
    let arrow = Path()
    arrow.move(to: P(x: 294, y: 215))
    arrow.addLine(to: P(x: 346, y: 215))
    arrow.move(to: P(x: 333, y: 202))
    arrow.addLine(to: P(x: 346, y: 215))
    arrow.addLine(to: P(x: 333, y: 228))
    ctx.inside(stroke(arrow, 4)) {
        ctx.shade([color(0x8ACCE9), color(0x169AC0)], P(x: 294, y: 215), P(x: 346, y: 215))
    }
}

for size in [16, 32, 128, 256, 512] {
    for density in 1...2 {
        let px = size * density
        let suffix = density == 2 ? "@2x" : ""
        let path = iconset.appendingPathComponent("icon_\(size)x\(size)\(suffix).png")
        try draw(path, px, px, CGFloat(px) / 1024, icon)
    }
}
try draw(output.appendingPathComponent("Installer.png"), 640, 380, 1, installer)

// Use Apple's encoder for the special 16- and 32-pixel ARGB representations.
let icns = output.appendingPathComponent("AppIcon.icns")
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["--convert", "icns", "--output", icns.path, iconset.path]
try iconutil.run()
iconutil.waitUntilExit()
guard iconutil.terminationStatus == 0, NSImage(contentsOf: icns)?.isValid == true else {
    fputs("Run iconutil in an ordinary macOS terminal to build AppIcon.icns.\n", stderr)
    exit(1)
}
