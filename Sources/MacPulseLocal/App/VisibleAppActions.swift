import AppKit
import ApplicationServices

@MainActor
enum VisibleAppActions {
    private static func quartz(_ point: NSPoint) -> CGPoint {
        CGPoint(x: point.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - point.y)
    }

    // Show the resolved app in a searchable panel while the command runs.
    static func showSearch(name: String, icon: NSImage) async {
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 112),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .windowBackgroundColor
        panel.hasShadow = true
        panel.ignoresMouseEvents = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 112))
        view.wantsLayer = true
        view.layer?.cornerRadius = 16
        view.layer?.masksToBounds = true
        let field = NSTextField(labelWithString: "")
        field.frame = NSRect(x: 18, y: 72, width: 324, height: 25)
        field.font = .systemFont(ofSize: 19)
        view.addSubview(field)
        let image = NSImageView(frame: NSRect(x: 18, y: 15, width: 38, height: 38))
        image.image = icon
        view.addSubview(image)
        let result = NSTextField(labelWithString: name)
        result.frame = NSRect(x: 68, y: 23, width: 270, height: 24)
        result.font = .systemFont(ofSize: 15, weight: .semibold)
        view.addSubview(result)
        image.isHidden = true
        result.isHidden = true
        panel.contentView = view
        let screen = NSScreen.main?.visibleFrame ?? .zero
        panel.setFrameOrigin(NSPoint(x: screen.midX - 180, y: screen.midY + 70))
        panel.orderFrontRegardless()
        let cursor = CursorCompanion.shared
        await cursor.travel(to: quartz(NSPoint(x: panel.frame.minX + 32, y: panel.frame.maxY - 28)), caption: "App search")
        for character in name {
            if Task.isCancelled { panel.orderOut(nil); return }
            field.stringValue.append(character)
            try? await Task.sleep(for: .milliseconds(55))
        }
        image.isHidden = false
        result.isHidden = false
        await cursor.travel(to: quartz(NSPoint(x: panel.frame.minX + 38, y: panel.frame.minY + 34)), caption: "Open · \(name)")
        try? await Task.sleep(for: .milliseconds(250))
        panel.orderOut(nil)
    }

    static func closeWindow(of app: NSRunningApplication, title: String) async -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(root, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window, CFGetTypeID(window) == AXUIElementGetTypeID() else { return false }
        let win = unsafeBitCast(window, to: AXUIElement.self)
        var button: CFTypeRef?
        guard AXUIElementCopyAttributeValue(win, kAXCloseButtonAttribute as CFString, &button) == .success,
              let button, CFGetTypeID(button) == AXUIElementGetTypeID() else { return false }
        let close = unsafeBitCast(button, to: AXUIElement.self)
        var position: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(close, kAXPositionAttribute as CFString, &position) == .success,
              AXUIElementCopyAttributeValue(close, kAXSizeAttribute as CFString, &size) == .success,
              let position, let size, CFGetTypeID(position) == AXValueGetTypeID(),
              CFGetTypeID(size) == AXValueGetTypeID() else { return false }
        var p = CGPoint.zero, s = CGSize.zero
        guard AXValueGetValue(unsafeBitCast(position, to: AXValue.self), .cgPoint, &p),
              AXValueGetValue(unsafeBitCast(size, to: AXValue.self), .cgSize, &s) else { return false }
        await CursorCompanion.shared.travel(to: CGPoint(x: p.x + s.width / 2, y: p.y + s.height / 2), caption: "Close · \(title)")
        guard !Task.isCancelled else { return false }
        return AXUIElementPerformAction(close, kAXPressAction as CFString) == .success
    }
}
