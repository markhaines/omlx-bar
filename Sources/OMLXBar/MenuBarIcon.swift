import AppKit

/// The status item: a chip marked "AI", drawn 16.5 pt across. The SF Symbols "cpu" is smaller and says nothing about AI.
/// Solid while the model works, an arrow while it loads, a "!" while the server is down.
enum MenuBarIcon {
    private static var cache: [ServerState: NSImage] = [:]

    static func image(_ state: ServerState) -> NSImage {
        if let cached = cache[state] { return cached }
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            draw(state)
            return true
        }
        image.isTemplate = true
        cache[state] = image
        return image
    }

    private static func draw(_ state: ServerState) {
        NSColor.black.set()
        let solid = state == .generating || state == .prefilling
        let body = NSBezierPath(roundedRect: NSRect(x: 3, y: 3, width: 12, height: 12), xRadius: 2.6, yRadius: 2.6)
        body.lineWidth = 1.5
        body.stroke()
        if solid { body.fill() }

        let pins = NSBezierPath()
        for p in [6, 9, 12] as [CGFloat] {
            for (a, b) in [(0.75, 2.5), (15.5, 17.25)] as [(CGFloat, CGFloat)] {
                pins.move(to: NSPoint(x: p, y: a)); pins.line(to: NSPoint(x: p, y: b))
                pins.move(to: NSPoint(x: a, y: p)); pins.line(to: NSPoint(x: b, y: p))
            }
        }
        pins.lineWidth = 1.2
        pins.stroke()

        // Letters are cut out of the solid chip.
        if solid { NSGraphicsContext.current?.compositingOperation = .clear }
        let mark = NSBezierPath()
        mark.lineWidth = 1.3
        mark.lineCapStyle = .round
        mark.lineJoinStyle = .round
        func line(_ points: (CGFloat, CGFloat)...) {
            mark.move(to: NSPoint(x: points[0].0, y: points[0].1))
            for p in points.dropFirst() { mark.line(to: NSPoint(x: p.0, y: p.1)) }
        }
        switch state {
        case .loading:
            line((9, 5.9), (9, 11.9))
            line((6.6, 9.6), (9, 12), (11.4, 9.6))
        case .offline:
            line((9, 5.9), (9, 9.4))
            line((9, 12), (9, 12.05))
        default:
            line((5.4, 11.9), (7.7, 6.1), (10, 11.9))
            line((6.2, 10.1), (9.2, 10.1))
            line((12.4, 6.1), (12.4, 11.9))
        }
        mark.stroke()
    }
}
