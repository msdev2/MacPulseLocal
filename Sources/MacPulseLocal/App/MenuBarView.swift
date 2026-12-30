import SwiftUI

struct MenuBarView: View {
    @ObservedObject var environment: AppEnvironment
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button {
            environment.navigate(to: "dashboard")
            NSApp.activate(ignoringOtherApps: true)
            openWindow(id: "main")
        } label: { Label("Open MacPulse Local", systemImage: "macwindow") }
        Button {
            environment.floatingPanel.rewriteSelection(environment: environment)
        } label: { Label("Rewrite selection · \(environment.voice.binding(for: .rewrite).display)", systemImage: "wand.and.stars") }
        Button {
            environment.floatingPanel.toggle(environment: environment)
        } label: { Label("Floating Chat · \(environment.voice.binding(for: .chat).display)", systemImage: "bubble.left.and.bubble.right") }
        Toggle(isOn: Binding(get: { environment.bubbleVisible }, set: { environment.setBubbleVisible($0) })) {
            Label("Show Floating Bubble", systemImage: "app.dashed")
        }
        if environment.clipper.enabled {
            Divider()
            Menu {
                let recent = Array(environment.clipper.records.filter { !$0.pinned }.prefix(5))
                let pinned = environment.clipper.records.filter(\.pinned)
                if !recent.isEmpty {
                    Section("Recent 5") {
                        ForEach(recent) { record in copyButton(record) }
                    }
                }
                if !pinned.isEmpty {
                    Section("Pinned") {
                        ForEach(pinned) { record in copyButton(record) }
                    }
                }
                if recent.isEmpty && pinned.isEmpty { Text("No copied items") }
                Divider()
                Button { environment.clipboardPopup.show(environment.clipper) } label: {
                    Label("Show all clips", systemImage: "list.bullet")
                }
            } label: { Label("Clipboard", systemImage: "clipboard") }
        }
        Divider()
        Button { NSApp.terminate(nil) } label: { Label("Quit", systemImage: "power") }
    }

    private func copyButton(_ record: ClipRecord) -> some View {
        Button { environment.clipper.copy(record) } label: {
            Label(String(record.title.replacingOccurrences(of: "\n", with: " ").prefix(48)),
                  systemImage: record.thumbnail != nil ? "photo" : (record.pinned ? "pin" : "doc.text"))
        }
    }
}
