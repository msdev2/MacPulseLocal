import AppKit
import ApplicationServices
import AVFoundation
import SwiftUI
import ServiceManagement
import UniformTypeIdentifiers

private struct VoiceCaptureControl: View {
    @ObservedObject var voice: VoiceShortcut
    var body: some View {
        HStack {
            Button { voice.toggleVoice() } label: {
                Label(voice.active ? "Stop listening" : "Start listening",
                      systemImage: voice.active ? "mic.slash" : "mic.fill")
            }.buttonStyle(PremiumButtonStyle(prominent: !voice.active))
            Spacer()
            Text(voice.active ? "\(Int(voice.inputLevelDB)) dB" : "Mic off")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        if voice.micSilentWarning {
            Text("No microphone signal. Check the selected input in System Settings → Sound.")
                .font(.caption).foregroundStyle(.orange)
        }
    }
}

private struct SpeakerEnrollmentSheet: View {
    @ObservedObject var speaker: SpeakerVerifier
    let name: String
    let stopVoice: () -> Void
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            WorkspaceSectionHeader(title: "Speaker recognition", subtitle: "Dono lines apni normal voice mein padhein.", icon: "person.wave.2")
            let english = speaker.enrolling && speaker.enrollmentProgress >= 0.5
            VStack(alignment: .leading, spacing: 8) {
                Label("1 · Hindi", systemImage: "text.bubble").font(.headline)
                Text("आज मौसम अच्छा है। मुझे अपने काम की योजना बनानी है।")
            }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
                .background(Color.indigo.opacity(english ? 0.04 : 0.12), in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 8) {
                Label("2 · English", systemImage: "text.bubble").font(.headline)
                Text("Please open my calendar and tell me what is planned for tomorrow.")
            }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
                .background(Color.indigo.opacity(english ? 0.12 : 0.04), in: RoundedRectangle(cornerRadius: 12))
            if speaker.enrolling { ProgressView(value: speaker.enrollmentProgress) }
            if !speaker.enrollmentStatus.isEmpty { Text(speaker.enrollmentStatus).font(.caption).foregroundStyle(.secondary) }
            HStack {
                Button(speaker.enrolling ? "Cancel recording" : "Close") {
                    if speaker.enrolling { speaker.cancelEnrollment() }
                    close()
                }
                Spacer()
                Button("Start recording") {
                    speaker.enrollFromMicrophone(name: name, durationSeconds: 12, bilingual: true, stopVoiceFirst: stopVoice)
                }.buttonStyle(PremiumButtonStyle(prominent: true)).disabled(speaker.enrolling)
            }
        }.padding(22).frame(width: 450)
    }
}

struct SettingsView: View {
    @ObservedObject var environment: AppEnvironment
    @State private var models: [OllamaModel] = []
    @State private var selected = ""
    @State private var status = ""
    @State private var permissions = PermissionStatus(accessibility: false, screenRecording: false)
    @AppStorage("speechVoice") private var speechVoice = ReplyVoice.piperFast
    @AppStorage("speechLanguage") private var speechLanguage = "hinglish"
    @AppStorage("speechThreshold") private var speechThreshold = -42.0
    @AppStorage("autoMicSensitivity") private var autoMicSensitivity = true
    @AppStorage("speechModel") private var speechModel = SpeechModelManager.mlxModelID
    @AppStorage("voiceMatchMode") private var voiceMatchMode = VoiceMatchMode.all.rawValue
    @AppStorage("voiceMatchThreshold") private var voiceMatchThreshold = 0.80
    @State private var speakerName = SpeakerVerifier.shared.profile?.name ?? "My Voice"
    @ObservedObject private var speaker = SpeakerVerifier.shared
    @AppStorage("visionModel") private var visionModel = "qwen2.5vl:7b"
    @AppStorage("intentModel") private var intentModel = "qwen2.5vl:7b"
    @AppStorage("agentMode") private var agentMode = AgentMode.background.rawValue
    @AppStorage("allowAgentDrive") private var allowDrive = false
    @ObservedObject private var agent = AgentSession.shared
    @ObservedObject private var mcp = LocalMCPServer.shared
    @StateObject private var speechModels = SpeechModelManager()
    @AppStorage("cleanupUnusedDays") private var unusedDays = 30
    @State private var loginStatus = SMAppService.mainApp.status
    @State private var loginMessage = ""
    @State private var confirmDownload = false
    @State private var confirmProfileRemoval = false
    @State private var speakerSetup = false
    @State private var enableAfterEnrollment = false
    @State private var speakerSuccess = ""

    var body: some View {
        GeometryReader { geometry in
        let columns = geometry.size.width >= 1400 ? 4 : geometry.size.width >= 1000 ? 3 : geometry.size.width >= 650 ? 2 : 1
        ScrollView {
          VStack(alignment: .leading, spacing: 16) {
            MasonryLayout(columns: columns, spacing: 14) {
            ClipperSettings(manager: environment.clipper)
            SettingsCard("Selection tools", icon: "text.cursor") {
                Toggle("Show Speak and Rewrite above selected text", isOn: Binding(
                    get: { environment.selectionTools.enabled }, set: { environment.selectionTools.enabled = $0 }))
                Text("Requires Accessibility permission in apps that expose selected text.").font(.caption).foregroundStyle(.secondary)
                if !AXIsProcessTrusted() {
                    Button("Enable Accessibility") { environment.permissions.requestAccessibility() }
                    Button("Open Accessibility settings") { environment.permissions.openPrivacySettings("Privacy_Accessibility") }
                }
            }
            SettingsCard("Screenshot settings", icon: "camera.viewfinder") {
                Toggle("Play capture sound", isOn: Binding(get: { environment.screenshots.captureSound }, set: { environment.screenshots.captureSound = $0 }))
                Stepper("Delete after \(environment.screenshots.retentionDays) days", value: Binding(get: { environment.screenshots.retentionDays }, set: { environment.screenshots.retentionDays = $0 }), in: 1...365)
                Button("Clear screenshot history") { environment.screenshots.clear() }
            }
            SettingsCard("Floating bubble", icon: "app.dashed") {
                Toggle("Show Floating Bubble", isOn: Binding(get: { environment.bubbleVisible }, set: { environment.setBubbleVisible($0) }))
                HStack(spacing: 12) {
                    Image(nsImage: environment.bubbleImageData.flatMap { NSImage(data: $0) } ?? NSWorkspace.shared.icon(forFile: Bundle.main.bundlePath))
                        .resizable().scaledToFit().frame(width: 46, height: 46)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Bubble image").font(.headline)
                        Text("Apni image select karein ya default icon use karein.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Toggle("Animate icon", isOn: $environment.bubbleAnimated)
                BubblePresetPicker(environment: environment)
                HStack {
                    Button("Choose image…") { chooseBubbleImage() }
                    Button("Reset icon") { environment.setBubbleImage(nil) }
                }
            }
            SettingsCard("Startup", icon: "power") {
                Toggle("Start MacPulse when Mac starts", isOn: Binding(
                    get: { loginStatus == .enabled || loginStatus == .requiresApproval },
                    set: { setLoginItem($0) }))
                if loginStatus == .requiresApproval {
                    Text("Login Items mein MacPulse ko allow karein.").font(.caption).foregroundStyle(.secondary)
                    Button("Open Login Items") { SMAppService.openSystemSettingsLoginItems() }
                }
                if !loginMessage.isEmpty { Text(loginMessage).font(.caption).foregroundStyle(.secondary) }
            }
            SettingsCard("Mac Clear", icon: "internaldrive") {
                WorkspaceMenu(title: "Unused app period", selection: $unusedDays, options: [14, 30, 60, 90, 180], display: { "\($0) days" })
                Text("Apps without a recorded last use appear for review as usage unknown.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            SettingsCard("Local Ollama", icon: "cube.transparent") {
                WorkspaceMenu(title: "Model", selection: $selected, options: [""] + models.map(\.name), display: { $0.isEmpty ? "Select model" : $0 })
                .onChange(of: selected) { _, value in if !value.isEmpty { environment.ollama.selectModel(value) } }
                Button("Refresh models") { refresh() }
                Text(status).font(.caption)
                WorkspaceMenu(title: "Fast command model", selection: $intentModel, options: Array(Set(models.map(\.name) + [intentModel])).sorted())
                Text("Voice commands के लिए छोटा text model चुनें, जैसे qwen2.5:1.5b।")
                    .font(.caption).foregroundStyle(.secondary)
                WorkspaceMenu(title: "Screen agent vision model", selection: $visionModel, options: Array(Set(models.map(\.name) + [visionModel])).sorted())
                Text("Screen agent local vision model से स्क्रीन देखता है। हर action से पहले आपकी अनुमति लेता है।")
                    .font(.caption).foregroundStyle(.secondary)
            }
            SettingsCard("Reply voice", icon: "speaker.wave.2") {
                Text("Piper Hindi (Fast) ~50ms mein bolta hai. Chatterbox studio voice zyada natural hai (~7s).")
                    .font(.caption).foregroundStyle(.secondary)
                WorkspaceMenu(title: "Voice", selection: $speechVoice, options: ReplyVoice.allOptions)
                    .onChange(of: speechVoice) { _, _ in environment.voiceOutput.warm() }
                if ReplyVoice.isOutputMuted() {
                    Label("Mac का audio output muted है। Volume unmute करें।", systemImage: "speaker.slash.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
                Button("Preview voice") {
                    environment.voiceOutput.speak("नमस्ते। मैं आपकी मदद के लिए तैयार हूँ।")
                }
            }
            SettingsCard("Desktop control", icon: "cursorarrow") {
                Toggle("Allow Drive mode", isOn: $allowDrive)
                    .onChange(of: allowDrive) { _, enabled in
                        if !enabled && agentMode == AgentMode.drive.rawValue { agentMode = AgentMode.background.rawValue }
                    }
                WorkspaceMenu(title: "Screen control mode", selection: $agentMode,
                              options: AgentMode.allCases.filter { $0 != .drive || allowDrive }.map(\.rawValue),
                              display: { AgentMode(rawValue: $0)?.title ?? $0 })
                Text("Background: ऐप को target करता है। Drive: असली pointer/keyboard चलाता है। Dry run: सिर्फ preview। Guide: स्क्रीन पर समझाता है। Esc दो बार दबाकर रोकें।")
                    .font(.caption).foregroundStyle(.secondary)
                if agent.active { Button("Stop desktop task") { agent.stop() } }
                if !agent.steps.isEmpty {
                    DisclosureGroup("Last task steps") {
                        ForEach(agent.steps) { Text($0.message).font(.caption) }
                    }
                }
                Button("Clear screen annotations") { ScreenAnnotations.shared.clear() }
            }
            SettingsCard("Local MCP", icon: "network") {
                Text("Local agents को MacPulse tasks और screen access के लिए जोड़ें। हर task और screen request पर आपकी अनुमति ली जाएगी।")
                    .font(.caption).foregroundStyle(.secondary)
                if mcp.running {
                    Text(LocalMCPServer.endpoint).font(.caption.monospaced())
                    Button("Copy MCP connection") { mcp.copyConnection() }
                    Button("Stop MCP server") { mcp.stop() }
                } else {
                    Button("Start local MCP server") { mcp.start() }
                }
                if !mcp.status.isEmpty { Text(mcp.status).font(.caption) }
            }
            SettingsCard("Speech recognition", icon: "waveform") {
                VoiceCaptureControl(voice: environment.voice)
                let backend = SpeechModelManager.activeBackend()
                LabeledContent("Engine", value: backend.backend == "mlx" ? "Apple Silicon MLX GPU" : "CPU (faster-whisper)")
                WorkspaceMenu(title: "Whisper model", selection: $speechModel, options: speechModels.models,
                              display: { SpeechModelManager.displayName(for: $0) })
                    .disabled(speechModels.downloading)
                    .onChange(of: speechModel) { _, _ in environment.voice.warmSpeech() }
                if !speechModels.models.contains(SpeechModelManager.mlxModelID) {
                    Button("Download Whisper Large V3 Turbo (MLX)") { speechModels.downloadMLXTurbo() }
                        .disabled(speechModels.downloading)
                }
                if !speechModels.models.contains("faster-whisper-medium") {
                    Button("Download Whisper medium (CPU)") { confirmDownload = true }
                        .disabled(speechModels.downloading)
                }
                if speechModels.downloading { ProgressView().controlSize(.small) }
                if !speechModels.message.isEmpty { Text(speechModels.message).font(.caption) }
                WorkspaceMenu(title: "Language", selection: $speechLanguage, options: ["hinglish", "hi", "en", "auto"],
                              display: { ["hinglish": "Hindi + English (Hinglish)", "hi": "Hindi", "en": "English", "auto": "Automatic"][$0] ?? $0 })
                Toggle("Automatic microphone sensitivity", isOn: $autoMicSensitivity)
                LabeledContent("Mic threshold", value: "\(Int(speechThreshold)) dB")
                Slider(value: $speechThreshold, in: -65 ... -25, step: 1)
                if autoMicSensitivity {
                    LabeledContent("Effective threshold", value: "\(Int(environment.voice.effectiveThreshold)) dB")
                }
                LabeledContent("Input level", value: "\(Int(environment.voice.inputLevelDB)) dB")
                VoiceLatencyView(voice: environment.voice)
                Text("कम आवाज़ के लिए threshold कम करें।")
                    .font(.caption).foregroundStyle(.secondary)
            }
            SettingsCard("Speaker recognition", icon: "person.wave.2") {
                if !speakerSuccess.isEmpty {
                    Label(speakerSuccess, systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                }
                WorkspaceMenu(title: "Voice commands accept", selection: $voiceMatchMode, options: VoiceMatchMode.allCases.map(\.rawValue),
                              display: { VoiceMatchMode(rawValue: $0)?.title ?? $0 })
                    .onChange(of: voiceMatchMode) { _, mode in
                        if mode == VoiceMatchMode.enrolled.rawValue && speaker.profile == nil {
                            enableAfterEnrollment = true
                            voiceMatchMode = VoiceMatchMode.all.rawValue
                            speakerSetup = true
                        }
                    }
                if let profile = speaker.profile {
                    if voiceMatchMode == VoiceMatchMode.enrolled.rawValue {
                        Label("Active — सिर्फ '\(profile.name)' की आवाज़ स्वीकार होगी।", systemImage: "checkmark.shield.fill")
                            .font(.caption).foregroundStyle(.green)
                    } else {
                        Label("सभी voices (YouTube / system / अन्य) स्वीकार हो रही हैं।", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption).foregroundStyle(.orange)
                    }
                } else {
                    Text("Voice profile नहीं है। अभी सभी voices स्वीकार होंगी। सिर्फ अपनी voice के लिए पहले enroll करें।")
                        .font(.caption).foregroundStyle(.secondary)
                }
                TextField("Profile name", text: $speakerName)
                    .textFieldStyle(.plain).workspaceInput()
                    .onSubmit { speaker.renameProfile(speakerName) }
                if let profile = speaker.profile {
                    LabeledContent("Enrolled profile", value: "\(profile.name) · \(profile.createdAt.formatted(date: .abbreviated, time: .shortened))")
                } else {
                    LabeledContent("Enrolled profile", value: "None")
                }
                HStack {
                    Button(speaker.profile == nil ? "Enroll voice (5s)" : "Re-enroll voice (5s)") {
                        speakerSuccess = ""
                        speakerSetup = true
                    }
                    .disabled(speaker.enrolling)
                    if speaker.enrolling {
                        Button("Cancel") { speaker.cancelEnrollment() }
                    }
                    if speaker.profile != nil {
                        Button("Remove profile", role: .destructive) {
                            confirmProfileRemoval = true
                        }
                        .disabled(speaker.enrolling)
                    }
                }
                if speaker.enrolling {
                    ProgressView(value: speaker.enrollmentProgress)
                }
                if !speaker.enrollmentStatus.isEmpty {
                    Text(speaker.enrollmentStatus).font(.caption).foregroundStyle(.secondary)
                }
                LabeledContent("Match strictness", value: "\(Int((voiceMatchThreshold * 100).rounded()))%")
                Slider(value: $voiceMatchThreshold, in: 0.60 ... 0.92, step: 0.02)
                if !speaker.lastDecision.isEmpty {
                    Text("Last check: \(speaker.lastDecision)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("यह 100% local acoustic voiceprint (MFCC + pitch) से चलता है—अलग आवाज़ें पहचानने के लिए उपयोगी है; बहुत मिलती-जुलती आवाज़ें कभी-कभी match हो सकती हैं।")
                    .font(.caption).foregroundStyle(.secondary)
            }
            SettingsCard("Permissions", icon: "lock.shield") {
                LabeledContent("Accessibility", value: permissions.accessibility ? "Enabled" : "Unavailable to this app")
                if !permissions.accessibility {
                    Button("Set up cursor control") { environment.permissions.requestAccessibility() }
                    Text("macOS Accessibility mein MacPulse Local ko allow karein. Phir MacPulse par wapas aayein.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                LabeledContent("Screen Recording", value: permissions.screenRecording ? "Enabled" : "Unavailable to this app")
                LabeledContent("Microphone", value: permissions.microphone ? "Enabled" : "Needed for voice")
                if !permissions.microphone {
                    Button("Enable Microphone") {
                        Task { @MainActor in
                            await environment.permissions.requestMedia(.audio)
                            permissions = environment.permissions.status()
                        }
                    }
                }
                LabeledContent("Camera", value: permissions.camera ? "Enabled" : "Needed for video context")
                if !permissions.camera {
                    Button("Enable Camera") {
                        Task { @MainActor in
                            await environment.permissions.requestMedia(.video)
                            permissions = environment.permissions.status()
                        }
                    }
                }
                LabeledContent("Full Disk Access", value: diskAccessLabel)
                Menu("Review macOS Privacy Settings") {
                    Button("Accessibility") { environment.permissions.openPrivacySettings("Privacy_Accessibility") }
                    Button("Screen Recording") { environment.permissions.openPrivacySettings("Privacy_ScreenCapture") }
                    Button("Full Disk Access") { environment.permissions.openPrivacySettings("Privacy_AllFiles") }
                }
                if !permissions.accessibility || !permissions.screenRecording || permissions.fullDiskAccess != .enabled {
                    Text("Status running MacPulse process ke access par based hai. macOS mein ON hone par installed app ki entry check karein aur restart karein.")
                        .font(.caption).foregroundStyle(.secondary)
                    Button("Restart MacPulse") { environment.permissions.restartApp() }
                }
                Text("Full Disk Access sirf protected folders scan karne ke liye optional hai.").font(.caption)
                Button("Refresh permission status") { refreshPermissions() }
            }
            ShortcutSettingsView(voice: environment.voice)
            }
          }.padding(20).frame(maxWidth: .infinity, alignment: .leading)
        }
        }
        .background { WorkspaceBackdrop() }
        .sheet(isPresented: $confirmDownload) {
            ActionConfirmationSheet(title: "Download Whisper medium?",
                                    detail: "The model needs internet and several hundred MB of disk space. Audio stays local.",
                                    actionTitle: "Download model", icon: "arrow.down.circle",
                                    cancel: { confirmDownload = false },
                                    action: { confirmDownload = false; speechModels.downloadMedium() })
        }
        .sheet(isPresented: $confirmProfileRemoval) {
            ActionConfirmationSheet(title: "Remove voice profile?",
                                    detail: "Saved voice recognition profile remove ho jayegi. Dobara use karne ke liye voice enroll karein.",
                                    actionTitle: "Remove profile",
                                    cancel: { confirmProfileRemoval = false },
                                    action: { confirmProfileRemoval = false; speaker.clearProfile() })
        }
        .sheet(isPresented: $speakerSetup, onDismiss: {
            if speaker.enrolling { speaker.cancelEnrollment() }
            enableAfterEnrollment = false
        }) {
            SpeakerEnrollmentSheet(speaker: speaker, name: speakerName, stopVoice: { environment.voice.stopVoice() },
                                   close: { speakerSetup = false })
        }
        .onChange(of: speaker.enrollmentStatus) { _, status in
            if speakerSetup && status.hasSuffix("save हो गया है।") {
                speakerSuccess = status
                if enableAfterEnrollment { voiceMatchMode = VoiceMatchMode.enrolled.rawValue }
                speakerSetup = false
            }
        }
        .onAppear { loginStatus = SMAppService.mainApp.status; refreshPermissions(); refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            loginStatus = SMAppService.mainApp.status
            refreshPermissions()
        }
    }

    private func chooseBubbleImage() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url, let source = NSImage(contentsOf: url),
              source.size.width > 0, source.size.height > 0 else { return }
        let size = NSSize(width: 256, height: 256)
        let image = NSImage(size: size)
        image.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        let scale = min(size.width / source.size.width, size.height / source.size.height)
        let width = source.size.width * scale, height = source.size.height * scale
        source.draw(in: NSRect(x: (size.width - width) / 2, y: (size.height - height) / 2, width: width, height: height))
        image.unlockFocus()
        if let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
           let data = bitmap.representation(using: .png, properties: [:]) {
            environment.setBubbleImage(data)
        }
    }

    private func setLoginItem(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            loginMessage = ""
        } catch { loginMessage = error.localizedDescription }
        loginStatus = SMAppService.mainApp.status
    }

    private var diskAccessLabel: String {
        switch permissions.fullDiskAccess {
        case .enabled: "Enabled"
        case .denied: "Protected files unavailable"
        case .unknown: "Unable to determine"
        }
    }

    private func refreshPermissions() {
        let current = environment.permissions.status()
        permissions = current
        if !current.screenRecording {
            Task { @MainActor in
                if await environment.permissions.screenAccessAvailable() { permissions.screenRecording = true }
            }
        }
    }

    private func refresh() {
        Task { @MainActor in
            do {
                models = try await environment.ollama.models()
                selected = environment.ollama.selectedModel ?? ""
                status = "\(models.count) local models available"
            } catch { status = "Ollama connect nahi hua." }
        }
    }
}

private struct VoiceLatencyView: View {
    @ObservedObject var voice: VoiceShortcut
    var body: some View {
        if let ms = voice.lastTranscriptionMS {
            Text("Last transcription: \(String(format: "%.1f", Double(ms) / 1000)) sec")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}
