import SwiftUI

struct BubbleActionsView: View {
    @ObservedObject var environment: AppEnvironment
    @ObservedObject private var agent = AgentSession.shared
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            BubbleVoiceStatus(voice: environment.voice) { environment.voice.toggleVoice() }
            if agent.active {
                action("Stop desktop task", icon: "stop.circle.fill") { agent.stop() }
            }
            action("Chat", icon: "bubble.left.and.bubble.right.fill", shortcut: environment.voice.binding(for: .chat).display) {
                environment.floatingPanel.showChat(environment: environment)
            }
            action("Rewrite", icon: "text.cursor", shortcut: environment.voice.binding(for: .rewrite).display) {
                environment.floatingPanel.rewriteSelection(environment: environment)
            }
            action("Screenshot", icon: "camera.viewfinder") { screen(review: false) }
            action("Review screen", icon: "rectangle.dashed") { screen(review: true) }
            action("Dashboard", icon: "square.grid.2x2") { environment.openDashboard?() }
            action(environment.reminders.muted ? "Unmute reminders" : "Mute reminders", icon: "speaker.slash") {
                environment.reminders.muted.toggle()
            }
            action("Change bubble icon", icon: "sparkles") { environment.floatingPanel.showBubblePresets(environment: environment) }
            action("Hide bubble", icon: "eye.slash") { environment.setBubbleVisible(false) }
        }
        .padding(8).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
    }

    private func action(_ title: String, icon: String, shortcut: String? = nil, perform: @escaping () -> Void) -> some View {
        Button { close(); perform() } label: {
            HStack(spacing: 8) {
                Image(systemName: icon).frame(width: 20)
                Text(title).font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 0)
                if let shortcut {
                    Text(shortcut).font(.system(.caption2, design: .monospaced).weight(.semibold))
                        .padding(5).background(.white.opacity(0.18), in: RoundedRectangle(cornerRadius: 5))
                }
            }
            .padding(.horizontal, 12).frame(height: 38)
            .foregroundStyle(.white)
            .background(LinearGradient(colors: [.indigo, .blue], startPoint: .leading, endPoint: .trailing), in: Capsule())
            .shadow(color: .black.opacity(0.16), radius: 4, y: 2)
        }
        .buttonStyle(.plain).pointerCursor()
        .opacity(environment.bubbleMenuVisible ? 1 : 0)
        .scaleEffect(environment.bubbleMenuVisible ? 1 : 0.85, anchor: .bottomTrailing)
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.78), value: environment.bubbleMenuVisible)
    }

    private func screen(review: Bool) {
        Task { @MainActor in
            do {
                let result = try await (review ? environment.integrations.reviewScreen() : environment.integrations.captureScreenshotToClipboard())
                environment.publish(result)
            } catch { environment.publish(error.localizedDescription) }
            environment.floatingPanel.showChat(environment: environment)
        }
    }
}

private struct BubbleVoiceStatus: View {
    @ObservedObject var voice: VoiceShortcut
    let toggle: () -> Void
    var body: some View {
        Button(action: toggle) {
            HStack(spacing: 8) {
                Image(systemName: voice.active ? "waveform.circle.fill" : "mic.circle.fill")
                    .font(.title3).foregroundStyle(voice.active ? Color.green : Color.indigo)
                Text(voice.active ? "Voice on" : "Voice off").font(.subheadline.bold())
                Spacer()
                Text(voice.binding(for: .voice).display).font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            }.padding(10).background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.indigo.opacity(0.3)))
        }.buttonStyle(.plain).pointerCursor().help("Toggle continuous voice")
    }
}
