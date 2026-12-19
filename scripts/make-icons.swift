#!/usr/bin/env swift
// Generates Noctowl's icons: a crescent moon; "zz" in its hollow when asleep, an owl's eye when awake.
//   swift scripts/make-icons.swift
// Writes Resources/AppIcon.icns, Resources/MenuOn*.png, Resources/MenuOff*.png, images/icon.png
import AppKit

enum Style { case app, menuOn, menuOff }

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


/// A "Z" made of a stroked polyline; (x, y) is its bottom-left corner.
func zed(_ x: CGFloat, _ y: CGFloat, _ size: CGFloat, width: CGFloat) -> CGPath {
    let p = CGMutablePath()
    p.move(to: CGPoint(x: x, y: y + size))
    p.addLine(to: CGPoint(x: x + size, y: y + size))
    p.addLine(to: CGPoint(x: x, y: y))
    p.addLine(to: CGPoint(x: x + size, y: y))
    return p.copy(strokingWithWidth: width, lineCap: .round, lineJoin: .round, miterLimit: 4)
}

/// 256-unit coordinates (y up). The crescent uses the same construction as Bluesnooze's:
/// a circle as tall as the canvas, minus a smaller circle up and to the right of it.
func glyph(_ style: Style) -> CGPath {
    func circle(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: cx - r, y: cy - r, width: 2 * r, height: 2 * r), transform: nil)
    }
    let moon = circle(142, 128, 128).subtracting(circle(217, 155, 100))
    switch style {
    case .menuOff:
        // Asleep: two Z's (a little bolder than the app icon would need, to survive 18px).
        return moon.union(zed(158, 108, 34, width: 17).union(zed(186, 172, 50, width: 17)))
    case .menuOn, .app:
        // Awake: an owl's eye, a thin ring around a large pupil.
        let ring = circle(190, 158, 40).subtracting(circle(190, 158, 30))
        return moon.union(ring).union(circle(190, 158, 19))
    }
}

func render(_ style: Style, px: Int, margin: CGFloat, palette: Int = selectedPalette) -> Data {
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpaceCreateDeviceRGB(),
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let s = CGFloat(px)
    let raw = glyph(style)
    let b = raw.boundingBox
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
