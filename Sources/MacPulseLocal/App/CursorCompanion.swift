import AppKit
import SwiftUI

// A click-through companion. Coordinates passed in are Quartz screen coordinates.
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
            let panel = self.panel(size: NSSize(width: 76, height: 76))
            panel.contentView = NSHostingView(rootView: CursorMarker())
            marker = panel
        }
        let captionPanel = panel(size: NSSize(width: 280, height: 38))
        captionPanel.contentView = NSHostingView(rootView:
            Text(caption).font(.system(size: 13, weight: .semibold))
                .lineLimit(1).padding(.horizontal, 12).padding(.vertical, 7)
                .foregroundStyle(.white).background(Color.indigo, in: Capsule())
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
        marker?.setFrameOrigin(NSPoint(x: p.x - 38, y: p.y - 38))
        guard let label else { return }
        let screen = NSScreen.screens.first { $0.frame.contains(p) } ?? NSScreen.main
        let bounds = screen?.visibleFrame ?? .zero
        let x = min(max(p.x + 32, bounds.minX + 4), bounds.maxX - 284)
        let y = min(max(p.y + 14, bounds.minY + 4), bounds.maxY - 42)
        label.setFrameOrigin(NSPoint(x: x, y: y))
    }

    func travel(to target: CGPoint, caption: String, drive: Bool = false) async {
        let pointer = CGEvent(source: nil)?.location ?? target
        let start = drive ? pointer : (lastPosition ?? pointer)
        show(at: start, caption: caption)
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            move(to: target)
            if drive { MouseControl.moveDriveCursor(to: target) }
            return
        }
        for step in 1...28 {
            if Task.isCancelled { return }
            let t = Double(step) / 28
            let eased = t * t * (3 - 2 * t)
            let point = CGPoint(x: start.x + (target.x - start.x) * eased,
                                y: start.y + (target.y - start.y) * eased)
            move(to: point)
            if drive { MouseControl.moveDriveCursor(to: point) }
            try? await Task.sleep(for: .milliseconds(16))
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
            try? await Task.sleep(for: .milliseconds(1800))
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

private struct CursorMarker: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion)) { timeline in
            let phase = reduceMotion ? 0.5 : timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)
            ZStack {
                Circle().fill(.indigo.opacity(0.22)).frame(width: 44, height: 44)
                Circle().stroke(.cyan, lineWidth: 3).frame(width: 44, height: 44)
                Circle().stroke(.indigo.opacity(1 - phase), lineWidth: 2)
                    .frame(width: 44 + 30 * phase, height: 44 + 30 * phase)
                CursorArrow().fill(Color.indigo)
                    .overlay(CursorArrow().stroke(.white, lineWidth: 1.5))
                    .frame(width: 20, height: 26).offset(x: 3, y: 4)
                    .shadow(color: .black.opacity(0.3), radius: 3)
            }
        }
        .frame(width: 76, height: 76)
        .accessibilityHidden(true)
    }
}

private struct CursorArrow: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: .zero)
            p.addLine(to: CGPoint(x: rect.width, y: rect.height * 0.64))
            p.addLine(to: CGPoint(x: rect.width * 0.58, y: rect.height * 0.68))
            p.addLine(to: CGPoint(x: rect.width * 0.74, y: rect.height))
            p.addLine(to: CGPoint(x: rect.width * 0.47, y: rect.height))
            p.addLine(to: CGPoint(x: rect.width * 0.30, y: rect.height * 0.73))
            p.addLine(to: CGPoint(x: 0, y: rect.height * 0.90))
            p.closeSubpath()
        }
    }
}
