import AppKit
import ApplicationServices
import SwiftUI

@MainActor
final class SelectionToolsController {
    private var global: Any?
    private var local: Any?
    private var panel: NSPanel?
    private var revision = UUID()
    private var pollTimer: Timer?
    private var lastSelection: String?
    private var mouseDown: NSPoint?
    private var fallbackPID: pid_t?
    private var selectionPlayback: UUID?
    private final class Hosting: NSHostingView<AnyView> {
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "selectionToolsEnabled") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "selectionToolsEnabled"); if !newValue { hide() } }
    }
    func start(environment: AppEnvironment) {
        guard pollTimer == nil else { return }
        AXUIElementSetMessagingTimeout(AXUIElementCreateSystemWide(), 0.3)
        let timer = Timer(timeInterval: 0.7, repeats: true) { [weak self, weak environment] _ in
            Task { @MainActor in
                guard let self, let environment else { return }
                await self.poll(environment)
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
        global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp, .keyUp, .keyDown]) { [weak self, weak environment] event in
            Task { @MainActor in
                guard let self, let environment else { return }
                if event.type == .keyDown {
                    if event.keyCode == 53 { self.dismiss(environment) }
                    return
                }
                if event.type == .leftMouseDown { self.mouseDown = NSEvent.mouseLocation; self.fallbackPID = nil; self.hide() }
                else { self.changed(event, environment: environment) }
            }
        }
        local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseUp, .keyUp, .leftMouseDown, .keyDown]) { [weak self, weak environment] event in
            if let self, let environment {
                if event.type == .keyDown {
                    if event.keyCode == 53 && self.panel?.isVisible == true { self.dismiss(environment); return nil }
                    return event
                }
                if event.type == .leftMouseDown {
                    if self.panel?.frame.contains(NSEvent.mouseLocation) != true { self.mouseDown = NSEvent.mouseLocation; self.fallbackPID = nil; self.hide() }
                } else if self.panel?.frame.contains(NSEvent.mouseLocation) != true {
                    self.changed(event, environment: environment)
                }
            }
            return event
        }
    }
    private func poll(_ environment: AppEnvironment, allowCopy: Bool = false) async {
        guard enabled, AXIsProcessTrusted() else { hide(); lastSelection = nil; return }
        let accessible = await SelectedTextService.capture(allowCopy: false)
        let selection: SelectedTextService?
        if let accessible {
            selection = accessible
            fallbackPID = nil
        } else if allowCopy {
            selection = await SelectedTextService.capture(allowCopy: true)
            fallbackPID = selection?.pid
        } else {
            if fallbackPID == NSWorkspace.shared.frontmostApplication?.processIdentifier { return }
            selection = nil
        }
        guard let selection else {
            if lastSelection != nil { hide(); lastSelection = nil }
            return
        }
        let key = "\(selection.pid):\(selection.text)"
        guard key != lastSelection else { return }
        lastSelection = key
        let mouse = NSEvent.mouseLocation
        let anchor = selection.screenBounds ?? CGRect(x: mouse.x, y: mouse.y, width: 1, height: 1)
        show(selection, bounds: anchor, environment: environment)
    }
    private func dismiss(_ environment: AppEnvironment) {
        guard panel?.isVisible == true || selectionPlayback != nil else { return }
        hide()
        if selectionPlayback == environment.voiceOutput.playbackID { environment.voiceOutput.stop() }
        selectionPlayback = nil
    }
    private func hide() { revision = UUID(); panel?.orderOut(nil) }
    private func changed(_ event: NSEvent, environment: AppEnvironment) {
        guard enabled else { hide(); return }
        if event.type == .keyUp && !event.modifierFlags.contains(.shift) { return }
        let dragged = event.type == .leftMouseUp && mouseDown.map { hypot($0.x - NSEvent.mouseLocation.x, $0.y - NSEvent.mouseLocation.y) > 5 } == true
        mouseDown = nil
        let id = UUID(); revision = id
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(180))
            guard revision == id else { return }
            await poll(environment, allowCopy: dragged)
        }
    }
    private func show(_ selection: SelectedTextService, bounds: CGRect, environment: AppEnvironment) {
        if panel == nil {
            let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.level = .statusBar; p.isOpaque = false; p.backgroundColor = .clear
            p.hasShadow = true; p.hidesOnDeactivate = false; p.isReleasedWhenClosed = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel = p
        }
        guard let panel else { return }
        panel.contentView = Hosting(rootView: AnyView(HStack(spacing: 4) {
            Button {
                environment.voiceOutput.speak(selection.text)
                self.selectionPlayback = environment.voiceOutput.playbackID
                panel.orderOut(nil)
            } label: { Image(systemName: "speaker.wave.2.fill").frame(width: 28, height: 26) }.help("Speak selection")
            Button {
                panel.orderOut(nil)
                environment.floatingPanel.rewrite(selection: selection, environment: environment)
            } label: { Image(systemName: "wand.and.stars").frame(width: 28, height: 26) }.help("Rewrite selection")
        }.buttonStyle(.plain).pointerCursor().padding(4).background(.regularMaterial, in: Capsule())))
        let area = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: bounds.midX, y: bounds.midY)) })?.visibleFrame ?? NSScreen.main?.visibleFrame
        guard let area else { return }
        let x = min(max(bounds.midX - 36, area.minX + 8), area.maxX - 80)
        let y = bounds.maxY + 6 <= area.maxY - 34 ? bounds.maxY + 6 : max(area.minY + 8, bounds.minY - 38)
        panel.setFrame(NSRect(x: x, y: y, width: 76, height: 34), display: true)
        panel.orderFrontRegardless()
    }
}
