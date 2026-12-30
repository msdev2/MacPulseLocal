import AppKit
import SwiftUI

private final class ChatPanel: NSPanel {
    override var canBecomeKey: Bool { true }
}

@MainActor
final class FloatingPanelController {
    private var panel: NSPanel?
    private var bubble: NSPanel?
    private var actions: NSPanel?
    private var nudge: NSPanel?
    private var presetWindow: NSPanel?

    func showBubblePresets(environment: AppEnvironment) {
        if presetWindow == nil {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 440, height: 245),
                                styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
            panel.title = "Animated bubble icons"
            panel.isReleasedWhenClosed = false
            panel.level = .floating
            panel.center()
            panel.contentView = NSHostingView(rootView: BubblePresetPicker(environment: environment, onSelect: { [weak panel] in
                panel?.orderOut(nil)
            }).padding(16))
            presetWindow = panel
        }
        NSApp.activate(ignoringOtherApps: true)
        presetWindow?.makeKeyAndOrderFront(nil)
    }
    private weak var environment: AppEnvironment?

    func showNudge(_ text: String) {
        nudge?.orderOut(nil)
        let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 300, height: 70),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.contentView = NSHostingView(rootView: Text(text).font(.callout).padding(12)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12)))
        if let frame = NSScreen.main?.visibleFrame { panel.setFrameOrigin(NSPoint(x: frame.maxX - 320, y: frame.maxY - 170)) }
        panel.orderFrontRegardless()
        nudge = panel
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self, weak panel] in
            panel?.orderOut(nil)
            if self?.nudge === panel { self?.nudge = nil }
        }
    }
    private var outsideMonitor: Any?
    private var localMonitor: Any?

    private func positionNearBubble(_ window: NSWindow, size: NSSize) {
        let anchor = bubble?.frame ?? NSRect(x: NSEvent.mouseLocation.x, y: NSEvent.mouseLocation.y, width: 1, height: 1)
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(anchor) }) ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        let width = min(size.width, visible.width - 16)
        let height = min(size.height, visible.height - 16)
        let gap: CGFloat = 10
        let above = visible.maxY - anchor.maxY - gap
        let below = anchor.minY - visible.minY - gap
        let left = anchor.minX - visible.minX - gap
        let right = visible.maxX - anchor.maxX - gap
        if max(above, below) < height && max(left, right) >= width {
            let x = left >= right ? anchor.minX - gap - width : anchor.maxX + gap
            let y = min(max(anchor.maxY - height, visible.minY + 8), visible.maxY - height - 8)
            window.setFrame(NSRect(x: x, y: y, width: width, height: height), display: true)
            return
        }
        let y: CGFloat
        if above >= height || above > below { y = anchor.maxY + gap }
        else { y = anchor.minY - gap - height }
        let x = min(max(anchor.maxX - width, visible.minX + 8), visible.maxX - width - 8)
        let clampedY = min(max(y, visible.minY + 8), visible.maxY - height - 8)
        window.setFrame(NSRect(x: x, y: clampedY, width: width, height: height), display: true)
    }

    func bubbleMoved() {
        if let panel, panel.isVisible { positionNearBubble(panel, size: NSSize(width: 420, height: 480)) }
        if let actions, actions.isVisible { positionNearBubble(actions, size: NSSize(width: 290, height: 435)) }
    }

    func toggleActions(environment: AppEnvironment) {
        self.environment = environment
        installDismissal()
        if environment.bubbleMenuVisible { closeActions(); return }
        if actions == nil {
            let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.level = .floating
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.contentView = NSHostingView(rootView: BubbleActionsView(environment: environment) { [weak self] in self?.closeActions() })
            actions = panel
        }
        if let actions { positionNearBubble(actions, size: NSSize(width: 290, height: 435)); actions.orderFrontRegardless() }
        environment.bubbleMenuVisible = true
        updateBubble(true)
    }

    func closeActions() {
        environment?.bubbleMenuVisible = false
        updateBubble(false)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, self.environment?.bubbleMenuVisible != true else { return }
            self.actions?.orderOut(nil)
        }
    }
    private func updateBubble(_ expanded: Bool) {
        if let control = bubble?.contentView as? BubbleControl { control.expanded = expanded; control.needsDisplay = true }
    }

    private func installDismissal() {
        guard outsideMonitor == nil else { return }
        outsideMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.dismissOutside() }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self, NSApp.modalWindow == nil else { return event }
            if event.type == .keyDown && event.keyCode == 53 {
                if self.panel?.isVisible == true || self.rewritePanel?.isVisible == true || self.actions?.isVisible == true {
                    self.environment?.voice.stopVoice()
                    self.closeChat()
                    self.rewritePanel?.orderOut(nil)
                    self.closeActions()
                    return nil
                }
            }
            if event.type != .keyDown { self.dismissOutside() }
            return event
        }
    }

    private func closeChat() {
        // Hiding the panel must not stop recording or cancel an in-flight task.
        panel?.orderOut(nil)
    }

    private func dismissOutside() {
        guard NSApp.modalWindow == nil else { return }
        let point = NSEvent.mouseLocation
        if NSApp.windows.contains(where: { $0.isVisible && $0.frame.contains(point) &&
            (String(describing: type(of: $0)).localizedCaseInsensitiveContains("popover") ||
             String(describing: type(of: $0)).localizedCaseInsensitiveContains("transient")) }) { return }
        if bubble?.frame.contains(point) == true { return }
        if actions?.frame.contains(point) != true { closeActions() }
        // A click in the target app is not a request to cancel the task.
        if panel?.frame.contains(point) != true { closeChat() }
        if rewritePanel?.frame.contains(point) != true { rewritePanel?.orderOut(nil) }
    }

    func showBubble(environment: AppEnvironment) {
        if bubble == nil {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 56, height: 56),
                                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.level = .floating
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.isMovable = false
            panel.isMovableByWindowBackground = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.contentView = BubbleControl(environment: environment)
            if let frame = NSScreen.screens.first?.visibleFrame {
                let saved = UserDefaults.standard.string(forKey: "bubbleOrigin").map(NSPointFromString)
                let visible = saved.map { point in NSScreen.screens.contains { $0.visibleFrame.intersects(NSRect(origin: point, size: NSSize(width: 56, height: 56))) } } ?? false
                let origin = visible ? saved! : NSPoint(x: frame.maxX - 68, y: frame.maxY - 68)
                let rect = NSRect(origin: origin, size: panel.frame.size)
                panel.setFrameOrigin(BubbleControl.cornerOrigin(for: rect, near: NSPoint(x: rect.midX, y: rect.midY)))
            }
            bubble = panel
        }
        bubble?.orderFrontRegardless()
    }

    func hideBubble() { closeActions(); bubble?.orderOut(nil) }

    private var rewritePanel: NSPanel?
    private var cachedSelection: SelectedTextService?
    private var selectionRefresh = UUID()

    func prepareRewriteSelection() {
        let revision = UUID()
        selectionRefresh = revision
        Task { @MainActor in
            let selection = await SelectedTextService.capture(allowCopy: false)
            guard selectionRefresh == revision else { return }
            cachedSelection = selection
        }
    }

    func rewriteSelection(environment: AppEnvironment) {
        installDismissal()
        Task { @MainActor in
            let live = await SelectedTextService.capture()
            let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
            let cached = cachedSelection.flatMap { entry in
                front == entry.pid || front == ProcessInfo.processInfo.processIdentifier ? entry : nil
            }
            let selection = front == ProcessInfo.processInfo.processIdentifier ? (cached ?? live) : (live ?? cached)
            presentRewrite(selection: selection, environment: environment)
        }
    }

    func rewrite(selection: SelectedTextService, environment: AppEnvironment) {
        installDismissal()
        presentRewrite(selection: selection, environment: environment)
    }

    private func presentRewrite(selection: SelectedTextService?, environment: AppEnvironment) {
        rewritePanel?.orderOut(nil)
        let panel = ChatPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
        panel.title = "MacPulse Rewrite"
        panel.level = .floating
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let anchor = selection?.screenBounds
        let (frame, edge, pointer) = rewritePlacement(anchor: anchor ??
            SelectedTextService.applicationBounds(selection?.pid ?? NSWorkspace.shared.frontmostApplication?.processIdentifier))
        panel.setFrame(frame, display: false)
        panel.contentView = NSHostingView(rootView: RewritePopupShell(edge: edge, pointer: pointer, showsPointer: anchor != nil) {
            RewriteView(selection: selection, ollama: environment.ollama,
                        hideForReplacement: { [weak panel] in panel?.orderOut(nil) },
                        restoreAfterFailure: { [weak panel] in panel?.makeKeyAndOrderFront(nil) },
                        close: { [weak panel] in panel?.orderOut(nil) })
        })
        panel.setFrame(frame, display: true)
        panel.makeKeyAndOrderFront(nil)
        rewritePanel = panel
    }

    private func rewritePlacement(anchor: CGRect?) -> (NSRect, RewritePointerEdge, CGFloat) {
        let fallback = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1000, height: 700)
        let anchor = anchor ?? CGRect(x: fallback.midX, y: fallback.midY, width: 1, height: 1)
        let screen = NSScreen.screens.first(where: { $0.frame.intersects(anchor) }) ?? NSScreen.main
        let visible = screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1000, height: 700)
        let width = min(460, visible.width - 16), height = min(440, visible.height - 16)
        let gap: CGFloat = 5
        func clamp(_ value: CGFloat, _ low: CGFloat, _ high: CGFloat) -> CGFloat { min(max(value, low), max(low, high)) }
        let x = clamp(anchor.midX - width / 2, visible.minX + 8, visible.maxX - width - 8)
        let y = clamp(anchor.midY - height / 2, visible.minY + 8, visible.maxY - height - 8)
        if anchor.minY - visible.minY >= height + gap + 8 {
            let frame = CGRect(x: x, y: anchor.minY - gap - height, width: width, height: height)
            return (frame, .top, clamp(anchor.midX - frame.minX, 18, width - 18))
        }
        if visible.maxY - anchor.maxY >= height + gap + 8 {
            let frame = CGRect(x: x, y: anchor.maxY + gap, width: width, height: height)
            return (frame, .bottom, clamp(anchor.midX - frame.minX, 18, width - 18))
        }
        if visible.maxX - anchor.maxX >= width + gap + 8 {
            let frame = CGRect(x: anchor.maxX + gap, y: y, width: width, height: height)
            return (frame, .leading, clamp(frame.maxY - anchor.midY, 18, height - 18))
        }
        if anchor.minX - visible.minX >= width + gap + 8 {
            let frame = CGRect(x: anchor.minX - gap - width, y: y, width: width, height: height)
            return (frame, .trailing, clamp(frame.maxY - anchor.midY, 18, height - 18))
        }
        let frame = CGRect(x: x, y: clamp(anchor.minY - gap - height, visible.minY + 8, visible.maxY - height - 8),
                           width: width, height: height)
        return (frame, .top, clamp(anchor.midX - frame.minX, 18, width - 18))
    }

    func showChat(environment: AppEnvironment) {
        if panel?.isVisible != true { toggle(environment: environment) }
    }

    func toggle(environment: AppEnvironment) {
        self.environment = environment
        installDismissal()
        closeActions()
        if let panel, panel.isVisible {
            closeChat()
            return
        }
        if panel == nil {
            let panel = ChatPanel(contentRect: NSRect(x: 0, y: 0, width: 420, height: 480),
                                styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.title = "MacPulse"
            panel.isOpaque = false
            panel.backgroundColor = .clear
            panel.hasShadow = true
            panel.level = .floating
            panel.hidesOnDeactivate = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.isReleasedWhenClosed = false
            panel.contentView = NSHostingView(rootView: FloatingWidgetView(environment: environment) { [weak self] in self?.closeChat() })
            self.panel = panel
        }
        if let panel { positionNearBubble(panel, size: NSSize(width: 420, height: 480)) }
        panel?.makeKeyAndOrderFront(nil)
    }
}

private struct BubbleView: View {
    @ObservedObject var environment: AppEnvironment
    var body: some View {
        Button {
            environment.floatingPanel.toggle(environment: environment)
        } label: {
            Image(systemName: "waveform")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 54, height: 54)
                .background(LinearGradient(colors: [.indigo, .teal], startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("Open Chat") { environment.floatingPanel.toggle(environment: environment) }
            Button("Hide Bubble") { environment.setBubbleVisible(false) }
        }
        .accessibilityLabel("MacPulse floating bubble")
    }
}
