// Draws the app icon into Resources/Assets.xcassets: swift scripts/make-icon.swift
import AppKit

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.current = context
    context.cgContext.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    func color(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
    // Apple's macOS grid: an 824 pt tile centred on 1024.
    let tile = NSBezierPath(roundedRect: NSRect(x: 100, y: 100, width: 824, height: 824), xRadius: 185, yRadius: 185)
    NSGradient(starting: color(0x10141F), ending: color(0x2B3550))!.draw(in: tile, angle: 90)

    let accent = NSGradient(starting: color(0x2F7BFF), ending: color(0x42E0B0))!
    let chip = NSBezierPath()
    for p in [392, 512, 632] as [CGFloat] {
        for r in [NSRect(x: p - 22, y: 222, width: 44, height: 580), NSRect(x: 222, y: p - 22, width: 580, height: 44)] {
            chip.append(NSBezierPath(roundedRect: r, xRadius: 22, yRadius: 22))
        }
    }
    chip.append(NSBezierPath(roundedRect: NSRect(x: 292, y: 292, width: 440, height: 440), xRadius: 92, yRadius: 92))
    accent.draw(in: chip, angle: 45)
    color(0x141A28).setFill()
    NSBezierPath(roundedRect: NSRect(x: 332, y: 332, width: 360, height: 360), xRadius: 58, yRadius: 58).fill()

    let mark = NSBezierPath()
    mark.lineWidth = 46
    mark.lineCapStyle = .round
    mark.lineJoinStyle = .round
    mark.move(to: NSPoint(x: 392, y: 414)); mark.line(to: NSPoint(x: 476, y: 610)); mark.line(to: NSPoint(x: 560, y: 414))
    mark.move(to: NSPoint(x: 424, y: 474)); mark.line(to: NSPoint(x: 528, y: 474))
    mark.move(to: NSPoint(x: 632, y: 414)); mark.line(to: NSPoint(x: 632, y: 610))
    NSColor.white.setStroke()
    mark.stroke()
    context.flushGraphics()
    return rep.representation(using: .png, properties: [:])!
}

let set = URL(fileURLWithPath: "Resources/Assets.xcassets/AppIcon.appiconset")
var images: [[String: String]] = []
for size in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let name = "icon_\(size)@\(scale)x.png"
        try draw(size * scale).write(to: set.appending(path: name))
        images.append(["idiom": "mac", "size": "\(size)x\(size)", "scale": "\(scale)x", "filename": name])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys]).write(to: set.appending(path: "Contents.json"))
