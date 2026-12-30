import SwiftUI
import AppKit

struct ClipboardView: View {
    @ObservedObject var manager: ClipboardManager
    var choose: ((ClipRecord) -> Void)?
    @State private var search = ""
    @State private var pinnedOnly = false
    @State private var hovered: UUID?
    private var visible: [ClipRecord] {
        manager.records.filter {
            (!pinnedOnly || $0.pinned) && (search.isEmpty || $0.title.localizedCaseInsensitiveContains(search))
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Clipper", systemImage: "clipboard").font(.system(.title3, design: .rounded).bold())
                Spacer()
                Toggle("Enabled", isOn: $manager.enabled).toggleStyle(.switch)
            }
            HStack {
                TextField("Search copied items", text: $search).textFieldStyle(.roundedBorder)
                Toggle("Pinned", isOn: $pinnedOnly).toggleStyle(.button)
                Button("Clear unpinned") { manager.clearUnpinned() }.disabled(manager.records.allSatisfy(\.pinned))
            }
            if !manager.enabled {
                Text("Clipper is off. Enable it to start keeping copies.").foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(visible) { record in
                        HStack(spacing: 8) {
                            Button { choose?(record) } label: {
                                HStack {
                                    if let image = record.thumbnail {
                                        Image(nsImage: image).resizable().scaledToFit().frame(width: 40, height: 32)
                                    } else { Image(systemName: "doc.text").foregroundStyle(.indigo).frame(width: 40) }
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(record.title).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                                        Text(record.date, style: .relative).font(.caption2).foregroundStyle(.secondary)
                                    }
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).pointerCursor()
                                .onHover { inside in hovered = inside ? record.id : nil }
                                .popover(isPresented: Binding(get: { hovered == record.id && record.thumbnail != nil },
                                                              set: { if !$0 { hovered = nil } }), arrowEdge: .trailing) {
                                    if let image = record.thumbnail {
                                        Image(nsImage: image).resizable().scaledToFit().frame(width: 240, height: 160).padding(8)
                                    }
                                }
                            Button { manager.pin(record) } label: { Image(systemName: record.pinned ? "pin.fill" : "pin") }
                                .help(record.pinned ? "Unpin" : "Pin")
                            Button { manager.remove(record) } label: { Image(systemName: "trash") }.help("Remove")
                        }.padding(8)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
                    }
                    if visible.isEmpty { Text("No copied items yet.").foregroundStyle(.secondary).padding(20) }
                }
            }
        }.padding(14)
    }
}

private struct ClipboardGlass: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = 10
        view.layer?.masksToBounds = true
        return view
    }
    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

private struct ClipboardBrowser: View {
    @ObservedObject var manager: ClipboardManager
    let paste: (ClipRecord) -> Void
    @State private var selected: UUID?
    @State private var query = ""
    @State private var pinned = false
    @State private var sidebar = false
    @State private var keyboardScrollID: UUID?
    let resize: (Bool) -> Void
    private var records: [ClipRecord] {
        let filtered = manager.records.filter { (!pinned || $0.pinned) && (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)) }
        return filtered.filter(\.pinned) + filtered.filter { !$0.pinned }
    }
    private var current: ClipRecord? { records.first { $0.id == selected } ?? records.first }

    private var pinnedRecords: [ClipRecord] { records.filter(\.pinned) }
    private var recentRecords: [ClipRecord] { records.filter { !$0.pinned } }

    private func sectionLabel(_ title: String) -> some View {
        Text(title).font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 8).padding(.top, 5)
    }

    private func row(_ record: ClipRecord) -> some View {
        HStack(spacing: 2) {
            Button { selected = record.id; paste(record) } label: {
                HStack(spacing: 7) {
                    if let image = record.thumbnail {
                        Image(nsImage: image).resizable().scaledToFill()
                            .frame(width: 25, height: 24).clipped()
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    } else {
                        Image(systemName: "doc.text").foregroundStyle(.indigo)
                            .frame(width: 25, height: 24)
                    }
                    Text(record.title).font(.system(size: 11)).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }.padding(.horizontal, 6).padding(.vertical, 3).contentShape(Rectangle())
                 .background(current?.id == record.id ? Color.accentColor.opacity(0.19) : .clear,
                             in: RoundedRectangle(cornerRadius: 6))
            }.buttonStyle(.plain).pointerCursor()
             .onHover { if $0 { selected = record.id } }
            Button { manager.pin(record) } label: {
                Image(systemName: record.pinned ? "pin.slash" : "pin")
                    .font(.system(size: 10)).foregroundStyle(record.pinned ? Color.accentColor : Color.secondary)
                    .frame(width: 22, height: 24)
            }.buttonStyle(.plain).help(record.pinned ? "Unpin" : "Pin")
        }.id(record.id)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "clipboard").foregroundStyle(.indigo)
                TextField("Search clips…", text: $query).textFieldStyle(.roundedBorder)
                Button { sidebar.toggle(); resize(sidebar) } label: {
                    Image(systemName: sidebar ? "sidebar.right" : "sidebar.trailing")
                }.help("Show or hide preview sidebar")
                Button { pinned.toggle() } label: {
                    Image(systemName: pinned ? "pin.fill" : "pin")
                }.help("Show pinned only")
            }.padding(9)
            Divider()
            HStack(spacing: 0) {
                GeometryReader { geometry in
                    let capacity = max(1, Int((geometry.size.height - 105) / 30))
                    VStack(alignment: .leading, spacing: 2) {
                        if !pinnedRecords.isEmpty {
                            sectionLabel("PINNED")
                            ForEach(pinnedRecords.prefix(capacity)) { record in row(record) }
                            if pinnedRecords.count > capacity {
                                Button {
                                    let env = AppEnvironment.shared
                                    env.navigate(to: "clipper")
                                    NSApp.activate(ignoringOtherApps: true)
                                    env.openWorkspace?("clipper")
                                } label: {
                                    Text("+ \(pinnedRecords.count - capacity) more pinned · Open Clipper")
                                        .font(.system(size: 10)).foregroundStyle(.secondary)
                                }.buttonStyle(.plain).padding(.horizontal, 8)
                            }
                            if !recentRecords.isEmpty { Divider().padding(.vertical, 3) }
                        }
                        if !recentRecords.isEmpty {
                            if !pinnedRecords.isEmpty { sectionLabel("RECENT") }
                            ScrollViewReader { proxy in
                                ScrollView {
                                    LazyVStack(spacing: 2) {
                                        ForEach(recentRecords) { record in row(record) }
                                    }.padding(.horizontal, 5)
                                }.onChange(of: keyboardScrollID) { _, id in
                                    if let id, recentRecords.contains(where: { $0.id == id }) { proxy.scrollTo(id) }
                                }
                            }
                        } else {
                            Spacer(minLength: 0)
                            if records.isEmpty {
                                Text("No clips found").font(.caption).foregroundStyle(.secondary).padding(12)
                            }
                            Spacer(minLength: 0)
                        }
                    }.padding(.vertical, 4).padding(.horizontal, 5)
                }.frame(minWidth: 200, maxWidth: .infinity)
                if sidebar {
                    Divider()
                    VStack(alignment: .leading, spacing: 7) {
                        if let record = current {
                            if let image = record.thumbnail {
                                Image(nsImage: image).resizable().scaledToFit()
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            } else {
                                ScrollView {
                                    Text(record.text ?? record.title).font(.system(size: 12))
                                        .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                                }.frame(maxHeight: .infinity)
                            }
                            Text(record.sourceApp ?? "Clipboard").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            HStack {
                                Button { manager.pin(record) } label: { Image(systemName: record.pinned ? "pin.slash" : "pin") }.help("Pin or unpin")
                                Button { manager.remove(record) } label: { Image(systemName: "trash") }.help("Remove")
                                Spacer(minLength: 0)
                                Button("Paste") { paste(record) }
                            }.buttonStyle(.borderless)
                        } else { Spacer() }
                    }.padding(8).frame(width: 150)
                }
            }
            Divider()
            HStack {
                Text("\(records.count) clips").font(.system(size: 10)).foregroundStyle(.secondary)
                Spacer()
                Button { manager.clearUnpinned() } label: {
                    Label("Clear unpinned", systemImage: "trash").font(.system(size: 10))
                }.buttonStyle(.plain).disabled(manager.records.allSatisfy(\.pinned))
            }.padding(.horizontal, 9).padding(.vertical, 7)
        }
        .onMoveCommand { direction in
            guard direction == .up || direction == .down, !records.isEmpty else { return }
            let index = records.firstIndex(where: { $0.id == current?.id }) ?? 0
            let id = records[min(max(0, index + (direction == .down ? 1 : -1)), records.count - 1)].id
            selected = id
            keyboardScrollID = id
        }
        .onSubmit { if let current { paste(current) } }
    }
}

@MainActor
final class ClipboardPopup {
    private var panel: NSPanel?
    private var target: pid_t?
    private var keyMonitor: Any?
    private var globalMonitor: Any?
    private var localClick: Any?
    private var globalClick: Any?
    private var expanded = false
    private final class Panel: NSPanel { override var canBecomeKey: Bool { true } }

    func show(_ manager: ClipboardManager) {
        target = NSWorkspace.shared.frontmostApplication?.processIdentifier
        if panel == nil {
            let p = Panel(contentRect: NSRect(x: 0, y: 0, width: 340, height: 440),
                          styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.level = .floating
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            p.contentView = NSHostingView(rootView: ClipboardBrowser(manager: manager, paste: { [weak self, weak manager] record in
                guard let self, let manager else { return }
                self.hide()
                manager.paste(record, into: self.target)
            }, resize: { [weak self] expanded in self?.resize(expanded) }).background {
                ClipboardGlass()
                RoundedRectangle(cornerRadius: 10).fill(
                    LinearGradient(colors: [.white.opacity(0.14), .white.opacity(0.015)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                ).allowsHitTesting(false)
            }.overlay {
                RoundedRectangle(cornerRadius: 10).strokeBorder(
                    LinearGradient(colors: [.white.opacity(0.55), .white.opacity(0.12), .white.opacity(0.28)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1
                ).allowsHitTesting(false)
            }.clipShape(RoundedRectangle(cornerRadius: 10)))
            panel = p
        }
        guard let panel else { return }
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main
        if let area = screen?.visibleFrame {
            let pinnedCount = manager.records.filter(\.pinned).count
            let width = min(expanded ? 510 : 340, area.width - 16)
            let height = min(max(440, CGFloat(pinnedCount) * 30 + 190), area.height - 16)
            panel.setFrame(NSRect(x: min(max(mouse.x, area.minX + 8), area.maxX - width - 8),
                                  y: min(max(mouse.y - height - 12, area.minY + 8), area.maxY - height - 8),
                                  width: width, height: height), display: true)
        }
        panel.makeKeyAndOrderFront(nil)
        if keyMonitor == nil {
            keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                if event.keyCode == 53 && self?.panel?.isVisible == true { self?.hide(); return nil }
                return event
            }
            localClick = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
                if let self, let panel = self.panel, panel.isVisible, !panel.frame.contains(NSEvent.mouseLocation) { self.hide() }
                return event
            }
            globalClick = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
                Task { @MainActor in
                    if let self, let panel = self.panel, !panel.frame.contains(NSEvent.mouseLocation) { self.hide() }
                }
            }
            globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
                if event.keyCode == 53 { Task { @MainActor in self?.hide() } }
            }
        }
    }
    private func resize(_ expanded: Bool) {
        self.expanded = expanded
        guard let panel, let area = panel.screen?.visibleFrame ?? NSScreen.main?.visibleFrame else { return }
        let old = panel.frame
        let width = min(expanded ? 510.0 : 340.0, area.width - 16)
        panel.setFrame(NSRect(x: min(old.minX, area.maxX - width - 8), y: old.minY, width: width, height: old.height), display: true)
    }
    private func hide() {
        panel?.orderOut(nil)
        if let localClick { NSEvent.removeMonitor(localClick); self.localClick = nil }
        if let globalClick { NSEvent.removeMonitor(globalClick); self.globalClick = nil }
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor); self.keyMonitor = nil }
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor); self.globalMonitor = nil }
    }
}

struct ClipperSettings: View {
    @ObservedObject var manager: ClipboardManager
    var body: some View {
        SettingsCard("Clipper", icon: "clipboard") {
            Toggle("Enable clipboard history", isOn: $manager.enabled)
            Stepper("Keep last \(manager.limit) items", value: $manager.limit, in: 5...500, step: 5)
            Text("Pinned items are kept separately. Passwords marked as concealed are skipped. History is stored locally.")
                .font(.caption).foregroundStyle(.secondary)
            Button("Clear unpinned items") { manager.clearUnpinned() }
        }
    }
}
