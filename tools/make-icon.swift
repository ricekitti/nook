// Draws Nook's app icon and writes Resources/AppIcon.icns.
// Run: swift tools/make-icon.swift
import AppKit

func draw(_ px: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = CGFloat(px) / 1024
    let ctx = NSGraphicsContext.current!.cgContext
    ctx.scaleBy(x: s, y: s)

    // macOS icon grid: 824pt rounded square centred in 1024
    let body = NSRect(x: 100, y: 100, width: 824, height: 824)
    let squircle = NSBezierPath(roundedRect: body, xRadius: 185, yRadius: 185)

    // soft drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -12), blur: 28, color: NSColor.black.withAlphaComponent(0.45).cgColor)
    NSColor.black.setFill(); squircle.fill()
    ctx.restoreGState()

    // background: deep night gradient
    squircle.addClip()
    NSGradient(colors: [NSColor(red: 0.17, green: 0.16, blue: 0.36, alpha: 1),
                        NSColor(red: 0.06, green: 0.06, blue: 0.12, alpha: 1)])!.draw(in: body, angle: -90)
    // a warm glow behind the island
    NSGradient(colors: [NSColor(red: 0.55, green: 0.45, blue: 1.0, alpha: 0.55), NSColor.clear])!
        .draw(fromCenter: NSPoint(x: 512, y: 640), radius: 0, toCenter: NSPoint(x: 512, y: 640), radius: 420, options: [])

    // the island: a black pill with a faint rim
    let island = NSRect(x: 232, y: 560, width: 560, height: 168)
    let pill = NSBezierPath(roundedRect: island, xRadius: 84, yRadius: 84)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 40, color: NSColor.black.withAlphaComponent(0.6).cgColor)
    NSColor.black.setFill(); pill.fill()
    ctx.restoreGState()
    NSColor.white.withAlphaComponent(0.12).setStroke()
    pill.lineWidth = 4; pill.stroke()

    // album art tile on the left
    let art = NSRect(x: island.minX + 44, y: island.midY - 44, width: 88, height: 88)
    let artPath = NSBezierPath(roundedRect: art, xRadius: 22, yRadius: 22)
    ctx.saveGState(); artPath.addClip()
    NSGradient(colors: [NSColor(red: 1.0, green: 0.42, blue: 0.55, alpha: 1), NSColor(red: 0.45, green: 0.3, blue: 1.0, alpha: 1)])!
        .draw(in: art, angle: -45)
    ctx.restoreGState()

    // waveform on the right
    let heights: [CGFloat] = [44, 88, 64, 100, 52]
    let barW: CGFloat = 16, gap: CGFloat = 12
    var x = island.maxX - 44 - CGFloat(heights.count) * barW - CGFloat(heights.count - 1) * gap
    for h in heights {
        let r = NSRect(x: x, y: island.midY - h / 2, width: barW, height: h)
        let bar = NSBezierPath(roundedRect: r, xRadius: barW / 2, yRadius: barW / 2)
        NSGradient(colors: [NSColor(red: 0.45, green: 0.95, blue: 0.75, alpha: 1), NSColor(red: 0.3, green: 0.7, blue: 1.0, alpha: 1)])!
            .draw(in: bar, angle: -90)
        x += barW + gap
    }

    // subtle top highlight on the squircle
    NSGradient(colors: [NSColor.white.withAlphaComponent(0.10), NSColor.clear])!
        .draw(in: NSRect(x: 100, y: 620, width: 824, height: 304), angle: -90)
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : FileManager.default.currentDirectoryPath)
let set = root.appendingPathComponent("Resources/AppIcon.iconset")
try? FileManager.default.removeItem(at: set)
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for (name, px) in [("16x16", 16), ("16x16@2x", 32), ("32x32", 32), ("32x32@2x", 64), ("128x128", 128),
                   ("128x128@2x", 256), ("256x256", 256), ("256x256@2x", 512), ("512x512", 512), ("512x512@2x", 1024)] {
    try draw(px).representation(using: .png, properties: [:])!.write(to: set.appendingPathComponent("icon_\(name).png"))
}
try draw(1024).representation(using: .png, properties: [:])!.write(to: root.appendingPathComponent("Resources/icon.png"))
let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", set.path, "-o", root.appendingPathComponent("Resources/AppIcon.icns").path]
try p.run(); p.waitUntilExit()
try? FileManager.default.removeItem(at: set)
print("wrote Resources/AppIcon.icns")
