import AppKit

@MainActor
final class ScreenAnnotations {
    static let shared = ScreenAnnotations()
    private var panels: [NSPanel] = []
    private var generation = UUID()

    func clear() {
        generation = UUID()
        panels.forEach { $0.orderOut(nil) }
        panels = []
    }

    func show(_ shape: String, from: CGPoint, to: CGPoint?, label: String, points: [CGPoint] = [], replace: Bool = true) {
        guard let primary = NSScreen.screens.first else { return }
        func appPoint(_ p: CGPoint) -> NSPoint { NSPoint(x: p.x, y: primary.frame.maxY - p.y) }
        let start = appPoint(from)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(start) }) else { return }
        func local(_ p: CGPoint) -> NSPoint {
            let point = appPoint(p)
            return NSPoint(x: point.x - screen.frame.minX, y: screen.frame.maxY - point.y)
        }
        if replace { clear() }
        let panel = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 3)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.contentView = AnnotationView(shape: shape, start: local(from), end: to.map(local), label: label, points: points.map(local))
        panel.setFrame(screen.frame, display: true)
        panel.orderFrontRegardless()
        panels.append(panel)
        let id = generation
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(12))
            if generation == id { clear() }
        }
    }
}

private final class AnnotationView: NSView {
    let shape: String
    let start: NSPoint
    let end: NSPoint?
    let label: String
    let points: [NSPoint]
    override var isFlipped: Bool { true }

    init(shape: String, start: NSPoint, end: NSPoint?, label: String, points: [NSPoint]) {
        self.shape = shape; self.start = start; self.end = end; self.label = label; self.points = points
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        let color = NSColor.systemCyan
        color.setStroke()
        let path = NSBezierPath()
        path.lineWidth = 4
        let finish = end ?? NSPoint(x: start.x + 30, y: start.y + 30)
        let rect = NSRect(x: min(start.x, finish.x), y: min(start.y, finish.y),
                          width: abs(finish.x - start.x), height: abs(finish.y - start.y))
        switch shape {
        case "highlight", "box":
            color.withAlphaComponent(0.16).setFill()
            let box = NSBezierPath(roundedRect: rect, xRadius: 8, yRadius: 8)
            box.fill(); box.lineWidth = 4; box.stroke()
        case "circle", "ellipse":
            color.withAlphaComponent(0.12).setFill()
            let oval = NSBezierPath(ovalIn: rect)
            oval.fill(); oval.lineWidth = 4; oval.stroke()
        case "arrow":
            path.move(to: start); path.line(to: finish)
            let angle = atan2(finish.y - start.y, finish.x - start.x)
            for offset in [-0.55, 0.55] {
                path.move(to: finish)
                path.line(to: NSPoint(x: finish.x - 17 * cos(angle + offset), y: finish.y - 17 * sin(angle + offset)))
            }
            path.stroke()
        case "line", "stroke", "pen", "marker":
            if shape == "marker" { color.withAlphaComponent(0.45).setStroke(); path.lineWidth = 14 }
            path.lineJoinStyle = .round
            path.lineCapStyle = .round
            path.move(to: start)
            for point in points { path.line(to: point) }
            if let end { path.line(to: end) }
            path.stroke()
        case "label", "card", "text", "answer", "step":
            break
        default:
            NSBezierPath(ovalIn: NSRect(x: start.x - 18, y: start.y - 18, width: 36, height: 36)).stroke()
        }
        guard !label.isEmpty else { return }
        let text = NSAttributedString(string: String(label.prefix(100)), attributes: [
            .font: NSFont.systemFont(ofSize: 14, weight: .semibold), .foregroundColor: NSColor.white
        ])
        let size = text.size()
        let x = max(4, min(start.x + 24, bounds.width - size.width - 24))
        let y = max(4, min(start.y + 24, bounds.height - size.height - 16))
        NSColor.systemIndigo.setFill()
        NSBezierPath(roundedRect: NSRect(x: x, y: y, width: size.width + 20, height: size.height + 12),
                     xRadius: 10, yRadius: 10).fill()
        text.draw(at: NSPoint(x: x + 10, y: y + 6))
    }
}
