import AppKit
import Combine

@MainActor
final class BubbleControl: NSView {
    var expanded = false
    private weak var environment: AppEnvironment?
    private var pendingClick: DispatchWorkItem?
    private var hoverTracking: NSTrackingArea?
    private let restingOpacity: CGFloat = 0.35
    private var listening = false
    private var thinking = false
    private var animationTimer: Timer?
    private var phase = 0.0
    private var subscription: AnyCancellable?
    private var imageSubscription: AnyCancellable?
    private var customIcon: NSImage?
    private var preset: BubblePreset = .pulse
    private var presetSubscription: AnyCancellable?
    private var animationSubscription: AnyCancellable?
    private var pressStart: NSPoint?
    private var windowStart: NSPoint = .zero
    private var dragging = false
    private var menuOpened = false
    private var longPress: DispatchWorkItem?
    private lazy var appIcon: NSImage? = Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap { NSImage(contentsOf: $0) }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.alphaValue = restingOpacity
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTracking { removeTrackingArea(hoverTracking) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverTracking = area
    }

    override func mouseEntered(with event: NSEvent) {
        window?.alphaValue = 1
        environment?.floatingPanel.prepareRewriteSelection()
    }
    override func mouseExited(with event: NSEvent) { window?.alphaValue = expanded || listening || thinking ? 1 : restingOpacity }

    init(environment: AppEnvironment) {
        self.environment = environment
        super.init(frame: NSRect(x: 0, y: 0, width: 56, height: 56))
        setAccessibilityLabel("MacPulse floating bubble")
        imageSubscription = environment.$bubbleImageData.sink { [weak self] data in
            self?.customIcon = data.flatMap { NSImage(data: $0) }
            self?.needsDisplay = true
        }
        presetSubscription = environment.$bubblePreset.sink { [weak self] preset in
            self?.preset = preset
            self?.updateAnimation()
        }
        animationSubscription = environment.$bubbleAnimated.sink { [weak self] _ in
            DispatchQueue.main.async { [weak self] in self?.updateAnimation() }
        }
        subscription = environment.$isListening.combineLatest(environment.$isThinking).sink { [weak self] values in
            guard let self else { return }
            self.listening = values.0
            self.thinking = values.1
            self.updateAnimation()
        }
    }

    private func updateAnimation() {
        let animate = environment?.bubbleAnimated == true || listening || thinking
        if animate && animationTimer == nil {
            let timer = Timer(timeInterval: 1.0 / 24, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.phase += 0.12
                    self.needsDisplay = true
                }
            }
            RunLoop.main.add(timer, forMode: .common)
            animationTimer = timer
        } else if !animate {
            animationTimer?.invalidate()
            animationTimer = nil
        }
        if listening || thinking || expanded { window?.alphaValue = 1 }
        else if let window { window.alphaValue = window.frame.contains(NSEvent.mouseLocation) ? 1 : restingOpacity }
        needsDisplay = true
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) unavailable") }
    override var acceptsFirstResponder: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        if expanded {
            let circle = NSBezierPath(ovalIn: bounds.insetBy(dx: 2, dy: 2))
            NSGradient(starting: .systemIndigo, ending: .systemTeal)?.draw(in: circle, angle: 35)
            NSColor.white.setStroke()
            let x = NSBezierPath()
            x.move(to: NSPoint(x: 20, y: 20)); x.line(to: NSPoint(x: 36, y: 36))
            x.move(to: NSPoint(x: 20, y: 36)); x.line(to: NSPoint(x: 36, y: 20))
            x.lineWidth = 3; x.lineCapStyle = .round; x.stroke()
            return
        }
        let animated = environment?.bubbleAnimated == true
        if preset == .custom, let icon = customIcon {
            NSGraphicsContext.saveGraphicsState()
            NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 13, yRadius: 13).addClip()
            let inset = animated ? CGFloat(1 + abs(sin(phase)) * 2) : 1
            icon.draw(in: bounds.insetBy(dx: inset, dy: inset))
            NSGraphicsContext.restoreGraphicsState()
        } else {
            preset.draw(in: bounds, phase: animated ? phase : 0)
        }
        if listening || thinking {
            let ring = NSBezierPath(ovalIn: bounds.insetBy(dx: 2, dy: 2))
            (thinking ? NSColor.systemYellow : NSColor.systemGreen).setStroke()
            ring.lineWidth = 3; ring.stroke()
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        window.alphaValue = 1
        pendingClick?.cancel()
        longPress?.cancel()
        pressStart = NSEvent.mouseLocation
        windowStart = window.frame.origin
        dragging = false
        menuOpened = false
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.pressStart != nil, !self.dragging else { return }
            self.menuOpened = true
            if let environment = self.environment { environment.floatingPanel.toggleActions(environment: environment) }
        }
        longPress = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: work)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window, let start = pressStart else { return }
        let point = NSEvent.mouseLocation
        let dx = point.x - start.x, dy = point.y - start.y
        if hypot(dx, dy) > 4 { dragging = true; longPress?.cancel() }
        guard dragging else { return }
        let proposed = NSPoint(x: windowStart.x + dx, y: windowStart.y + dy)
        let frame = NSRect(origin: proposed, size: window.frame.size)
        let screen = Self.nearestScreen(to: point)
        if let area = screen?.visibleFrame {
            window.setFrameOrigin(NSPoint(x: min(max(proposed.x, area.minX), area.maxX - frame.width),
                                          y: min(max(proposed.y, area.minY), area.maxY - frame.height)))
        } else { window.setFrameOrigin(proposed) }
        environment?.floatingPanel.bubbleMoved()
    }

    override func mouseUp(with event: NSEvent) {
        longPress?.cancel()
        guard pressStart != nil, let window, let environment else { return }
        pressStart = nil
        if dragging {
            dragging = false
            let target = Self.cornerOrigin(for: window.frame, near: NSEvent.mouseLocation)
            window.setFrameOrigin(target)
            UserDefaults.standard.set(NSStringFromPoint(target), forKey: "bubbleOrigin")
            environment.floatingPanel.bubbleMoved()
        } else if !menuOpened {
            if event.clickCount >= 2 {
                environment.floatingPanel.closeActions()
                environment.floatingPanel.rewriteSelection(environment: environment)
            } else if expanded {
                environment.floatingPanel.closeActions()
            } else if environment.isListening {
                environment.voice.stopVoice()
            } else {
                let work = DispatchWorkItem { [weak environment] in
                    guard let environment else { return }
                    environment.floatingPanel.toggle(environment: environment)
                }
                pendingClick = work
                DispatchQueue.main.asyncAfter(deadline: .now() + NSEvent.doubleClickInterval, execute: work)
            }
        }
        window.alphaValue = expanded || listening || thinking || window.frame.contains(NSEvent.mouseLocation) ? 1 : restingOpacity
    }

    private static func nearestScreen(to point: NSPoint) -> NSScreen? {
        func distance(_ screen: NSScreen) -> CGFloat {
            let r = screen.frame
            return hypot(max(r.minX - point.x, 0, point.x - r.maxX), max(r.minY - point.y, 0, point.y - r.maxY))
        }
        return NSScreen.screens.min { distance($0) < distance($1) }
    }

    static func cornerOrigin(for frame: NSRect, near point: NSPoint) -> NSPoint {
        guard let area = nearestScreen(to: point)?.visibleFrame else { return frame.origin }
        let gap: CGFloat = 20
        let x = min(max(frame.minX, area.minX + gap), area.maxX - frame.width - gap)
        let y = min(max(frame.minY, area.minY + gap), area.maxY - frame.height - gap)
        let edges = [NSPoint(x: area.minX + gap, y: y),
                     NSPoint(x: area.maxX - frame.width - gap, y: y),
                     NSPoint(x: x, y: area.maxY - frame.height - gap),
                     NSPoint(x: x, y: area.minY + gap)]
        return edges.min {
            hypot($0.x - frame.minX, $0.y - frame.minY) < hypot($1.x - frame.minX, $1.y - frame.minY)
        } ?? frame.origin
    }

    override func rightMouseDown(with event: NSEvent) { showMenu(with: event) }

    private func showMenu(with event: NSEvent) {
        guard let environment else { return }
        environment.floatingPanel.toggleActions(environment: environment)
    }
    @objc private func openChat() { if let environment { environment.floatingPanel.showChat(environment: environment) } }
    @objc private func rewrite() { if let environment { environment.floatingPanel.rewriteSelection(environment: environment) } }
    @objc private func hide() { environment?.setBubbleVisible(false) }
    @objc private func hourly() {
        if let environment { environment.reminders.hourly.toggle() }
    }
    @objc private func dashboard() {
        NSApp.activate(ignoringOtherApps: true)
        NSApp.windows.first(where: { $0.title == "MacPulse Local" })?.makeKeyAndOrderFront(nil)
    }
    @objc private func capture() { screenAction(review: false) }
    @objc private func review() { screenAction(review: true) }
    private func screenAction(review: Bool) {
        guard let environment else { return }
        Task { @MainActor in
            do {
                environment.statusMessage = try await (review ? environment.integrations.reviewScreen() : environment.integrations.captureScreenshotToClipboard())
            } catch { environment.statusMessage = error.localizedDescription }
            environment.floatingPanel.showChat(environment: environment)
        }
    }
}
