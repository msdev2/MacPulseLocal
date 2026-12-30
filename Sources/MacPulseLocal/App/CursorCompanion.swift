import AppKit
import SwiftUI

// Click-through spotlight ring that follows the real cursor during live desktop actions.
// Coordinates passed in are Quartz screen coordinates.
@MainActor
final class CursorCompanion {
    static let shared = CursorCompanion()
    private var marker: NSPanel?
    private var label: NSPanel?
    private var generation = UUID()
    private var lastPosition: CGPoint?
    var currentPosition: CGPoint? { lastPosition }

    private func panel(size: NSSize) -> NSPanel {
        let panel = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        return panel
    }

    private func screenPoint(_ point: CGPoint) -> NSPoint {
        NSPoint(x: point.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - point.y)
    }

    func show(at point: CGPoint, caption: String) {
        generation = UUID()
        if marker == nil {
            let panel = self.panel(size: NSSize(width: 68, height: 68))
            panel.contentView = NSHostingView(rootView: CursorHalo())
            marker = panel
        }
        let captionPanel = panel(size: NSSize(width: 280, height: 34))
        captionPanel.contentView = NSHostingView(rootView:
            Text(caption).font(.system(size: 12, weight: .semibold))
                .lineLimit(1).padding(.horizontal, 11).padding(.vertical, 6)
                .foregroundStyle(.white).background(Color.indigo.opacity(0.92), in: Capsule())
                .shadow(color: .black.opacity(0.2), radius: 4, y: 1)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        )
        label?.orderOut(nil)
        label = captionPanel
        move(to: point)
        marker?.orderFrontRegardless()
        label?.orderFrontRegardless()
    }

    private func move(to point: CGPoint) {
        lastPosition = point
        let p = screenPoint(point)
        marker?.setFrameOrigin(NSPoint(x: p.x - 34, y: p.y - 34))
        guard let label else { return }
        let screen = NSScreen.screens.first { $0.frame.contains(p) } ?? NSScreen.main
        let bounds = screen?.visibleFrame ?? .zero
        let x = min(max(p.x + 26, bounds.minX + 4), bounds.maxX - 284)
        let y = min(max(p.y + 12, bounds.minY + 4), bounds.maxY - 38)
        label.setFrameOrigin(NSPoint(x: x, y: y))
    }

    func travel(to target: CGPoint, caption: String, drive: Bool = false) async {
        let pointer = CGEvent(source: nil)?.location ?? target
        let start = drive ? pointer : (lastPosition ?? pointer)
        show(at: start, caption: caption)
        if drive { AgentSession.shared.dispatchingMotion = true }
        defer { if drive { AgentSession.shared.dispatchingMotion = false } }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            move(to: target)
            if drive { MouseControl.moveDriveCursor(to: target) }
            return
        }
        let steps = 22
        for step in 1...steps {
            if Task.isCancelled { return }
            let t = Double(step) / Double(steps)
            let eased = t * t * (3 - 2 * t)
            let point = CGPoint(x: start.x + (target.x - start.x) * eased,
                                y: start.y + (target.y - start.y) * eased)
            move(to: point)
            if drive { MouseControl.moveDriveCursor(to: point) }
            try? await Task.sleep(for: .milliseconds(12))
        }
    }

    func hide() {
        lastPosition = nil
        marker?.orderOut(nil)
        label?.orderOut(nil)
        label = nil
    }

    func finish() {
        let id = generation
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(1200))
            if generation == id { hide() }
        }
    }

    // Window bounds are in Quartz coordinates, as are accessibility positions.
    func windowCenter(for pid: pid_t) -> CGPoint? {
        guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for window in windows {
            guard (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid,
                  (window[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  rect.width > 80, rect.height > 60 else { continue }
            return CGPoint(x: rect.midX, y: rect.midY)
        }
        return nil
    }
}

// Halo spotlight ring centered on the real cursor — never draws a duplicate arrow.
private struct CursorHalo: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
            let phase = reduceMotion ? 0.5 : timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)
            ZStack {
                Circle().fill(.indigo.opacity(0.14)).frame(width: 34, height: 34)
                Circle().stroke(.cyan.opacity(0.9), lineWidth: 2.5).frame(width: 34, height: 34)
                Circle().stroke(.indigo.opacity(1 - phase), lineWidth: 2)
                    .frame(width: 34 + 28 * phase, height: 34 + 28 * phase)
                Circle().fill(.cyan).frame(width: 6, height: 6)
            }
        }
        .frame(width: 68, height: 68)
        .accessibilityHidden(true)
    }
}
