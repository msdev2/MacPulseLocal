import AppKit
import CoreGraphics

@MainActor
final class AreaCaptureController {
    private final class Window: NSWindow {
        override var canBecomeKey: Bool { true }
        override var canBecomeMain: Bool { false }
    }
    private var windows: [NSWindow] = []
    private var generation = UUID()

    func start(integrations: LocalIntegrations, completion: @escaping (CGImage) -> Void,
               failure: @escaping (String) -> Void) {
        cancel()
        let id = generation
        Task { @MainActor in
            do {
                var captures: [(NSScreen, CGImage)] = []
                for screen in NSScreen.screens {
                    guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { continue }
                    let target = LocalIntegrations.CaptureTarget(kind: .display, number: number.uint32Value, title: screen.localizedName)
                    let image = try await integrations.captureTarget(target)
                    captures.append((screen, image))
                }
                guard generation == id else { return }
                guard !captures.isEmpty else { throw CocoaError(.fileReadUnknown) }
                NSApp.activate(ignoringOtherApps: true)
                for (screen, image) in captures {
                    let window = Window(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                    window.level = .screenSaver
                    window.isReleasedWhenClosed = false
                    window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
                    window.contentView = AreaCaptureView(image: image, finish: { [weak self] cropped in
                        self?.cancel()
                        completion(cropped)
                    }, cancel: { [weak self] in self?.cancel() })
                    windows.append(window)
                    window.setFrame(screen.frame, display: true)
                    window.orderFrontRegardless()
                }
                let pointer = NSEvent.mouseLocation
                windows.first(where: { $0.frame.contains(pointer) })?.makeKeyAndOrderFront(nil)
            } catch {
                if generation == id { cancel(); failure(error.localizedDescription) }
            }
        }
    }
    private func cancel() {
        generation = UUID()
        for window in windows { window.orderOut(nil); window.close() }
        windows = []
    }
}

@MainActor
private final class AreaCaptureView: NSView {
    let image: CGImage
    let finish: (CGImage) -> Void
    let cancel: () -> Void
    private var start: NSPoint?
    private var selection: NSRect?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    init(image: CGImage, finish: @escaping (CGImage) -> Void, cancel: @escaping () -> Void) {
        self.image = image; self.finish = finish; self.cancel = cancel
        super.init(frame: .zero)
    }
    required init?(coder: NSCoder) { nil }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); window?.makeFirstResponder(self) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .crosshair) }
    override func draw(_ dirtyRect: NSRect) {
        NSImage(cgImage: image, size: bounds.size).draw(in: bounds, from: .zero, operation: .copy,
                                                       fraction: 1, respectFlipped: true, hints: nil)
        let shade = NSBezierPath(rect: bounds)
        if let selection { shade.appendRect(selection); shade.windingRule = .evenOdd }
        NSColor.black.withAlphaComponent(0.42).setFill(); shade.fill()
        if let r = selection {
            NSColor.white.setStroke()
            let border = NSBezierPath(rect: r); border.lineWidth = 1; border.stroke()
            let label = "\(Int(r.width * CGFloat(image.width) / max(1, bounds.width))) × \(Int(r.height * CGFloat(image.height) / max(1, bounds.height)))"
            (label as NSString).draw(at: NSPoint(x: r.minX + 5, y: max(5, r.minY - 22)),
                                     withAttributes: [.font: NSFont.monospacedSystemFont(ofSize: 12, weight: .medium),
                                                      .foregroundColor: NSColor.white])
        } else {
            ("Drag to capture an area · Esc to cancel" as NSString).draw(at: NSPoint(x: 22, y: 22),
                withAttributes: [.font: NSFont.systemFont(ofSize: 16, weight: .medium), .foregroundColor: NSColor.white])
        }
    }
    private func point(_ event: NSEvent) -> NSPoint {
        let p = convert(event.locationInWindow, from: nil)
        return NSPoint(x: min(max(p.x, 0), bounds.width), y: min(max(p.y, 0), bounds.height))
    }
    private func rect(_ a: NSPoint, _ b: NSPoint) -> NSRect {
        NSRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x-b.x), height: abs(a.y-b.y))
    }
    override func mouseDown(with event: NSEvent) {
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(self)
        start = point(event); selection = nil; needsDisplay = true
    }
    override func mouseDragged(with event: NSEvent) {
        if let start { selection = rect(start, point(event)); needsDisplay = true }
    }
    override func mouseUp(with event: NSEvent) {
        guard let start else { return }
        let r = rect(start, point(event))
        self.start = nil
        guard r.width >= 3, r.height >= 3 else { selection = nil; needsDisplay = true; return }
        let sx = CGFloat(image.width) / max(1, bounds.width), sy = CGFloat(image.height) / max(1, bounds.height)
        let pixels = CGRect(x: r.minX*sx, y: r.minY*sy, width: r.width*sx, height: r.height*sy).integral
            .intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        if let cropped = image.cropping(to: pixels) { finish(cropped) } else { cancel() }
    }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { cancel() } else { super.keyDown(with: event) }
    }
}
