import SwiftUI
import AppKit

struct ShortcutSettingsView: View {
    @ObservedObject var voice: VoiceShortcut
    @State private var recording: ShortcutAction?
    @State private var monitor: Any?
    @State private var message = ""

    var body: some View {
        SettingsCard("Keyboard shortcuts", icon: "keyboard") {
            ForEach(ShortcutAction.allCases, id: \.self) { action in
                HStack {
                    Text(action.title)
                    Spacer()
                    if voice.registrationErrors.contains(action) {
                        Text("Unavailable").font(.caption).foregroundStyle(.orange)
                    }
                    Button {
                        if recording == action { stop() } else { start(action) }
                    } label: {
                        Text(recording == action ? "Press shortcut…" : voice.binding(for: action).display)
                            .font(.system(.body, design: .monospaced))
                            .frame(minWidth: 90)
                    }
                    .buttonStyle(PremiumButtonStyle())
                    .tint(recording == action ? .accentColor : nil)
                }
            }
            Text("Shortcut button click karein, phir Control, Option ya Command ke saath key press karein. Escape se cancel.")
                .font(.caption).foregroundStyle(.secondary)
            if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.secondary) }
            Button("Restore default shortcuts") {
                stop()
                voice.resetBindings()
                message = "Default shortcuts restore ho gaye."
            }
        }
        .onDisappear { stop() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in stop() }
    }

    private func start(_ action: ShortcutAction) {
        guard !voice.active else { message = "Shortcut change karne se pehle continuous voice off karein."; return }
        stop()
        voice.suspendForRecording()
        recording = action
        message = "Naya key combination press karein."
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.keyCode == 53 {
                Task { @MainActor in stop(); message = "Change cancel hua." }
                return nil
            }
            guard let binding = ShortcutBinding(event: event) else {
                Task { @MainActor in message = "Control, Option ya Command ke saath supported key use karein." }
                return nil
            }
            Task { @MainActor in
                stop()
                if let error = voice.update(action, to: binding) { message = error }
                else { message = "\(action.title) save ho gaya." }
            }
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
        if recording != nil {
            recording = nil
            voice.resumeAfterRecording()
        }
    }
}

struct ChatShortcutHint: View {
    @ObservedObject var voice: VoiceShortcut
    var body: some View {
        Text("\(voice.binding(for: .chat).display)  ·  Chat")
            .font(.caption).foregroundStyle(.secondary)
    }
}
