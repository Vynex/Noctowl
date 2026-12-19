#!/usr/bin/env swift
// Generates Noctowl's icons: a crescent moon with an owl's eye in its hollow; slashed when disabled.
//   swift scripts/make-icons.swift
// Writes Resources/AppIcon.icns, Resources/MenuOn*.png, Resources/MenuOff*.png,
// Resources/MenuFrame1-30*.png (slash animation) and images/icon.png
import AppKit

enum Style: Equatable { case app, menuOn, menuOff, slashing(Double) }

func rgb(_ hex: Int) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255,
            blue: CGFloat(hex & 255) / 255, alpha: 1)
}

/// App icon gradients, bottom-left → middle → top-right.
let palettes: [(name: String, colors: [CGColor])] = [
    ("A Amber",      [rgb(0xE65100), rgb(0xFFA000), rgb(0xFFC93C)]),
    ("B Gold",       [rgb(0xD9480F), rgb(0xF9A602), rgb(0xFFD23F)]),
    ("C Honey",      [rgb(0xA35A00), rgb(0xD98E04), rgb(0xF2B01E)]),
    ("D Coral",      [rgb(0xF25C54), rgb(0xFF9F1C), rgb(0xFFC933)]),
    ("E Sunset",     [rgb(0xD1360F), rgb(0xFF8A00), rgb(0xFFCB2E)]),
    ("F Mustard",    [rgb(0xC77700), rgb(0xE8A200), rgb(0xFFCF40)]),
]
var selectedPalette = 3  // D Coral


/// 256-unit coordinates (y up). The crescent uses the same construction as Bluesnooze's:
/// a circle as tall as the canvas, minus a smaller circle up and to the right of it.
func glyph(_ style: Style) -> CGPath {
    func circle(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r), transform: nil)
    }
    let moon = circle(142, 128, 128).subtracting(circle(217, 155, 100))
    // Awake: an owl's eye, a thin ring around a large pupil.
    let awake = moon.union(circle(190, 158, 40).subtracting(circle(190, 158, 30))).union(circle(190, 158, 19))

    func clamp01(_ x: Double) -> Double { min(max(x, 0), 1) }
    func smooth(_ x: Double) -> Double { let c = clamp01(x); return c * c * (3 - 2 * c) }
    func easeOut(_ x: Double) -> Double { 1 - pow(1 - clamp01(x), 3) }

    /// The icon with a diagonal slash, `ms` milliseconds into the "turning off" animation
    /// (nil = finished). Modelled on the system's slashed symbols: the gap opens first, the slash
    /// draws quickly, overshoots a little and eases back, while the whole icon gives a small spring.
    func slashed(_ ms: Double?) -> CGPath {
        let from = CGPoint(x: 28, y: 228), to = CGPoint(x: 228, y: 28)
        var gap = 1.0, slash = 1.0, scale = 1.0
        if let t = ms {
            gap = easeOut((t - 15) / 40)
            slash = t <= 20 ? 0 : t <= 120 ? smooth((t - 20) / 100) * 1.08 : t <= 220 ? 1.08 : 1.08 - 0.08 * smooth((t - 220) / 250)
            scale = 1 - 0.09 * exp(-t / 160) * sin(2 * .pi * t / 300)
        }
        func line(_ reach: Double) -> CGMutablePath {
            let l = CGMutablePath()
            l.move(to: from)
            l.addLine(to: CGPoint(x: from.x + (to.x - from.x) * reach, y: from.y + (to.y - from.y) * reach))
            return l
        }
        func stroke(_ l: CGPath, _ width: CGFloat) -> CGPath {
            l.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 4)
        }
        // The gap is cut just ahead of the slash tip, so it opens only where the line is about to go.
        let haloReach = ms == nil ? 1.0 : slash > 0 ? min(1.08, max(slash, min(1, slash + 0.18))) : 0
        let halo = stroke(line(haloReach), CGFloat(34 * gap))
        var path = awake
        if gap > 0.001 { path = path.subtracting(halo) }
        if slash > 0.001 { path = path.union(stroke(line(slash), 16)) }
        var t = CGAffineTransform(translationX: 128, y: 128).scaledBy(x: CGFloat(scale), y: CGFloat(scale))
            .translatedBy(x: -128, y: -128)
        return path.copy(using: &t) ?? path
    }

    switch style {
    case .menuOff: return slashed(nil)
    case .slashing(let ms): return slashed(ms)
    case .menuOn, .app: return awake
    }
}

func render(_ style: Style, px: Int, margin: CGFloat, palette: Int = selectedPalette) -> Data {
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let s = CGFloat(px)
    let raw = glyph(style)
    let b = glyph(.menuOn).boundingBox   // same reference for every state, so frames never jump
    let k = (1 - 2 * margin) * s / max(b.width, b.height)
    var t = CGAffineTransform(translationX: s / 2, y: s / 2).scaledBy(x: k, y: k)
        .translatedBy(x: -b.midX, y: -b.midY)
    ctx.addPath(raw.copy(using: &t)!)
    if style == .app {
        ctx.clip()
        let colors = palettes[palette].colors as CFArray
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.5, 1])!
        ctx.drawLinearGradient(g, start: CGPoint(x: s * 0.15, y: s * 0.05), end: CGPoint(x: s * 0.85, y: s * 0.95), options: [])
    } else {
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        ctx.fillPath()
    }
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

func write(_ data: Data, _ path: String) {
    try! data.write(to: URL(fileURLWithPath: path))
}

// Preview: every palette on white and on dark.  swift scripts/make-icons.swift --sheet out.png
if CommandLine.arguments.count > 2, CommandLine.arguments[1] == "--sheet" {
    let cell = 220, n = palettes.count
    let w = cell * n, h = cell * 2
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(rgb(0xFFFFFF)); ctx.fill(CGRect(x: 0, y: cell, width: w, height: cell))
    ctx.setFillColor(rgb(0x1E1E22)); ctx.fill(CGRect(x: 0, y: 0, width: w, height: cell))
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    for (i, pal) in palettes.enumerated() {
        let img = NSBitmapImageRep(data: render(.app, px: 180, margin: 0.04, palette: i))!.cgImage!
        for row in 0..<2 { ctx.draw(img, in: CGRect(x: i * cell + 20, y: row * cell + 30, width: 180, height: 180)) }
        let color = NSColor(white: 0.5, alpha: 1)
        for row in 0..<2 {
            (pal.name as NSString).draw(at: NSPoint(x: i * cell + 20, y: row * cell + 8),
                withAttributes: [.font: NSFont.systemFont(ofSize: 13), .foregroundColor: color])
        }
    }
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
    exit(0)
}

let fm = FileManager.default
try? fm.createDirectory(atPath: "Resources", withIntermediateDirectories: true)
try? fm.createDirectory(atPath: "images", withIntermediateDirectories: true)

// Menu bar template images (18pt, @1x and @2x)
for (name, style) in [("MenuOn", Style.menuOn), ("MenuOff", Style.menuOff)] {
    write(render(style, px: 18, margin: 0.04), "Resources/\(name).png")
    write(render(style, px: 36, margin: 0.04), "Resources/\(name)@2x.png")
}

// Menu bar slash animation: 30 frames, 17 ms apart (about 60 per second), played in reverse to turn on
let frameCount = 30, frameMs = 17.0
for i in 1...frameCount {
    let t = Double(i) * frameMs
    write(render(.slashing(t), px: 18, margin: 0.04), "Resources/MenuFrame\(i).png")
    write(render(.slashing(t), px: 36, margin: 0.04), "Resources/MenuFrame\(i)@2x.png")
}

// App icon (.icns via iconset)
let set = "build-icon.iconset"
try? fm.removeItem(atPath: set)
try! fm.createDirectory(atPath: set, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] {
    write(render(.app, px: size, margin: 0.08), "\(set)/icon_\(size)x\(size).png")
    write(render(.app, px: size * 2, margin: 0.08), "\(set)/icon_\(size)x\(size)@2x.png")
}
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set, "-o", "Resources/AppIcon.icns"]
try! p.run(); p.waitUntilExit()
try? fm.removeItem(atPath: set)

// README logo
write(render(.app, px: 256, margin: 0.04), "images/icon.png")
print("Icons written.")
