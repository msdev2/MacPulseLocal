import SwiftUI
import UniformTypeIdentifiers
import AppKit

struct FloatingWidgetView: View {
    @ObservedObject var environment: AppEnvironment
    var close: () -> Void = {}
    @State private var draft = ""
    @State private var messages: [ChatMessage] = []
    @State private var context: [ChatMessage] = []
    @State private var attachments: [ChatAttachment] = []
    @State private var importing = false
    @State private var busy = false
    @State private var streaming = ""
    @State private var error = ""
    @State private var preview: Data?
    @State private var request: Task<Void, Never>?
    @State private var receivedReply: UUID?
    @State private var receivedVoice: UUID?
    @State private var copiedAll = false

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles").font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white).frame(width: 38, height: 38)
                    .background(LinearGradient(colors: [.purple, .indigo, .blue], startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 12))
                VStack(alignment: .leading, spacing: 1) {
                    Text("MacPulse Chat").font(.headline)
                    HStack(spacing: 5) {
                        Text("Local AI · Hinglish").font(.caption).foregroundStyle(.secondary)
                        let mode = AgentMode.selected
                        if mode == .dryRun || mode == .guide {
                            Text("· \(mode.title) (Preview only)")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.orange)
                        }
                    }
                }
                Spacer()
                if !messages.isEmpty {
                    Button { copyAllChat() } label: {
                        Label(copiedAll ? "Copied" : "Copy all", systemImage: copiedAll ? "checkmark" : "doc.on.doc")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(Color.secondary.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .pointerCursor()
                    .help("Copy entire conversation to clipboard")
                }
                Button { close() } label: { Image(systemName: "xmark.circle.fill").font(.title3) }
                    .buttonStyle(.plain).pointerCursor()
            }
            .padding(14)
            .background(.thinMaterial)
            .overlay(alignment: .bottom) { Divider() }

            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if messages.isEmpty {
                            Text("Kya help chahiye? Message likhein ya file attach karein.")
                                .foregroundStyle(.secondary).padding(12)
                        }
                        ForEach(messages) { message in
                            HStack {
                                if message.role == "user" { Spacer(minLength: 22) }
                                ChatMessageContent(content: message.content)
                                    .padding(10)
                                    .background(message.role == "user" ? Color.indigo.opacity(0.15) : Color.secondary.opacity(0.10),
                                                in: RoundedRectangle(cornerRadius: 13))
                                if message.role != "user" { Spacer(minLength: 22) }
                            }.id(message.id)
                        }
                        if let preview, let image = NSImage(data: preview) {
                            Image(nsImage: image).resizable().scaledToFit().frame(maxHeight: 180)
                            Button("Copy Image") {
                                NSPasteboard.general.clearContents()
                                NSPasteboard.general.writeObjects([image])
                            }
                            Button("Save Image") { saveImage(preview) }
                        }
                        if busy || environment.isThinking {
                            HStack(spacing: 8) {
                                ProgressView().controlSize(.small)
                                Text("सोच रहा हूँ…").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                        if !streaming.isEmpty {
                            Text(streaming).textSelection(.enabled).padding(10)
                                .background(.quaternary, in: RoundedRectangle(cornerRadius: 13))
                        }
                    }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: messages.count) { _, _ in
                    if let last = messages.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }

            Divider()
            VStack(alignment: .leading, spacing: 8) {
                VoiceLivePreview(voice: environment.voice, isThinking: environment.isThinking)
                if !environment.statusMessage.isEmpty && environment.statusMessage != "Ready" && !environment.voice.isProcessing {
                    Text(environment.statusMessage)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(
                            environment.statusMessage.contains("error") || environment.statusMessage.contains("fail") || environment.statusMessage.contains("silent")
                                ? Color.red
                                : (environment.statusMessage.contains("Doosri awaaz") || environment.statusMessage.contains("muted")
                                    ? Color.orange
                                    : Color.secondary)
                        )
                        .lineLimit(2)
                }
                CameraControls(camera: environment.camera)
                if !attachments.isEmpty {
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(attachments) { file in
                                HStack(spacing: 5) {
                                    Image(systemName: file.image == nil ? "doc" : "photo")
                                    Text(file.name).lineLimit(1)
                                    Button { attachments.removeAll { $0.id == file.id } } label: { Image(systemName: "xmark.circle.fill") }
                                        .buttonStyle(.plain).pointerCursor()
                                }.font(.caption).padding(6).background(.quaternary, in: Capsule())
                            }
                        }
                    }
                }
                if !error.isEmpty { Text(error).font(.caption).foregroundStyle(.red) }
                if !environment.quickSuggestions.isEmpty && !busy {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(environment.quickSuggestions, id: \.self) { suggestion in
                                Button {
                                    draft = suggestion
                                    send()
                                } label: {
                                    Text(suggestion)
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .foregroundStyle(Color.indigo)
                                        .background(Color.indigo.opacity(0.12), in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .pointerCursor()
                            }
                        }
                    }
                }
                HStack(alignment: .bottom, spacing: 10) {
                    Button { importing = true } label: { Image(systemName: "paperclip").font(.title3) }
                        .buttonStyle(.plain).pointerCursor().help("Attach image, PDF or text")
                    VoiceChatMicButton(voice: environment.voice)
                    TextField("Write a message…", text: $draft, axis: .vertical)
                        .textFieldStyle(.plain).workspaceInput().lineLimit(1...4)
                        .onSubmit { send() }
                    Button { send() } label: {
                        Image(systemName: "arrow.up").font(.system(size: 15, weight: .bold))
                            .foregroundStyle(.white).frame(width: 32, height: 32)
                            .background(Color.indigo, in: Circle())
                    }.buttonStyle(.plain).pointerCursor().disabled(busy || (draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && attachments.isEmpty))
                }
                .padding(9).background(.quaternary, in: RoundedRectangle(cornerRadius: 16))
            }.padding(12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .font(.system(.body, design: .rounded))
        .background { WorkspaceBackdrop() }
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(Color.indigo.opacity(0.28)).allowsHitTesting(false))
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .onAppear { receiveVoice(); receiveReply() }
        .onChange(of: environment.latestVoiceTranscript?.id) { _, _ in receiveVoice() }
        .onChange(of: environment.latestVoiceTranscript?.content) { _, _ in receiveVoice() }
        .onChange(of: environment.latestReply?.id) { _, _ in receiveReply() }
        .onChange(of: environment.chatCancelID) { _, _ in request?.cancel() }
        .dropDestination(for: URL.self) { urls, _ in
            addAttachments(urls)
            return true
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.image, .pdf, .text, .data], allowsMultipleSelection: true) { result in
            do {
                let urls = try result.get()
                addAttachments(urls)
            } catch { self.error = "File open nahi hui. Image, PDF ya text file (8 MB tak) select karein." }
        }
    }

    private func addAttachments(_ urls: [URL]) {
        guard attachments.count + urls.count <= 4 else { error = "Maximum 4 attachments."; return }
        do {
            attachments.append(contentsOf: try urls.map(ChatAttachment.load))
            error = ""
        } catch { self.error = "File open nahi hui. Image, PDF ya text file (8 MB tak) select karein." }
    }

    private func saveImage(_ data: Data) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "MacPulse UI Concept.png"
        panel.allowedContentTypes = [.png]
        if panel.runModal() == .OK, let url = panel.url {
            do { try data.write(to: url, options: .atomic) }
            catch { self.error = error.localizedDescription }
        }
    }

    private func receiveReply() {
        guard let reply = environment.latestReply, receivedReply != reply.id else { return }
        receivedReply = reply.id
        messages.append(reply)
        preview = environment.previewImage
    }

    private func copyAllChat() {
        let transcript = messages.map { msg in
            let speaker = msg.role == "user" ? "You" : "MacPulse"
            return "\(speaker): \(msg.content)"
        }.joined(separator: "\n\n")
        guard !transcript.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(transcript, forType: .string)
        copiedAll = true
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.6))
            copiedAll = false
        }
    }

    private func receiveVoice() {
        guard let message = environment.latestVoiceTranscript else { return }
        error = ""
        if let index = messages.firstIndex(where: { $0.id == message.id }) {
            messages[index] = message
        } else {
            receivedVoice = message.id
            messages.append(message)
        }
    }

    private func send() {
        guard !busy else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let files = attachments
        let cameraFrame = environment.camera.snapshot()
        guard !text.isEmpty || !files.isEmpty else { return }
        var content = text.isEmpty ? "Attached files ko explain karein." : text
        for file in files {
            if let body = file.text { content += "\n\nAttachment: \(file.name)\n\(body)" }
        }
        var images = files.compactMap { $0.image?.base64EncodedString() }
        if let cameraFrame { images.append(cameraFrame.base64EncodedString()) }
        let display = text + (files.isEmpty ? "" : "\n📎 " + files.map(\.name).joined(separator: ", "))
        let prior = context
        let userMessage = ChatMessage(role: "user", content: content, images: images.isEmpty ? nil : images)
        messages.append(ChatMessage(role: "user", content: display.isEmpty ? "Attachment" : display))
        draft = ""; attachments = []; error = ""; preview = nil; busy = true; environment.quickSuggestions = []
        request = Task { @MainActor in
            environment.beginThinking()
            defer { busy = false; environment.endThinking() }
            do {
                let style = ChatMessage(role: "system", content: OllamaClient.hinglishStyle)
                if files.isEmpty {
                    if cameraFrame != nil {
                        let answer = try await environment.ollama.conversation([style] + prior + [userMessage]) { streaming = $0 }
                        let reply = ChatMessage(role: "assistant", content: answer)
                        messages.append(reply)
                        context += [userMessage, reply]
                    } else {
                    let result = try await environment.intentRouter.route(text, history: prior, onUpdate: { streaming = $0 })
                    environment.quickSuggestions = result.suggestions
                    let reply = ChatMessage(role: "assistant", content: result.userMessage)
                    messages.append(reply)
                    context += [userMessage, reply]
                    preview = result.imageData
                    }
                } else {
                    let answer = try await environment.ollama.conversation([style] + prior + [userMessage]) { streaming = $0 }
                    let reply = ChatMessage(role: "assistant", content: answer)
                    messages.append(reply)
                    context += [userMessage, reply]
                }
            } catch is CancellationError { error = "Request cancel hui." }
            catch let urlError as URLError where urlError.code == .cancelled { error = "Request cancel hui." }
            catch { self.error = error.localizedDescription }
            streaming = ""
        }
    }
}

private struct VoiceLivePreview: View {
    @ObservedObject var voice: VoiceShortcut
    let isThinking: Bool
    @AppStorage("speechThreshold") private var speechThreshold = -42.0

    private var normalizedLevel: Double {
        let clamped = max(-80.0, min(0.0, voice.inputLevelDB))
        return (clamped + 80.0) / 80.0
    }

    var body: some View {
        if voice.active {
            VStack(alignment: .leading, spacing: 7) {
                if voice.isProcessing || voice.isPaused || isThinking {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(voice.isProcessing
                             ? "Mic paused · आवाज़ process हो रही है…"
                             : "Mic paused · AI सोच रहा / बोल रहा है…")
                            .font(.caption.weight(.medium))
                        Spacer()
                        Image(systemName: "mic.slash.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    HStack(spacing: 7) {
                        Image(systemName: voice.micSilentWarning ? "mic.slash" : (voice.speechDetected ? "waveform" : "mic"))
                            .foregroundStyle(voice.micSilentWarning ? Color.red : (voice.speechDetected ? Color.green : Color.indigo))
                            .symbolEffect(.variableColor.iterative, isActive: voice.speechDetected && !voice.micSilentWarning)
                        Text(voice.micSilentWarning
                             ? "Mic silent · Microphone permission/input check karein"
                             : (voice.speechDetected ? "Sun raha hoon…" : "Mic on · bolna shuru karein"))
                            .font(.caption.weight(.medium))
                        Spacer()
                        Text(voice.inputLevelDB <= -100 ? "-- dB" : "\(Int(voice.inputLevelDB.rounded())) dB")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    GeometryReader { geo in
                        let thresholdX = geo.size.width * ((max(-80.0, min(0.0, voice.effectiveThreshold)) + 80.0) / 80.0)
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.1))
                            Capsule()
                                .fill(voice.speechDetected ? Color.green : Color.indigo.opacity(0.75))
                                .frame(width: max(0, geo.size.width * normalizedLevel))
                            Rectangle()
                                .fill(Color.orange.opacity(0.85))
                                .frame(width: 2)
                                .offset(x: thresholdX)
                        }
                    }
                    .frame(height: 5)
                    if !voice.liveTranscript.isEmpty {
                        Text(voice.liveTranscript)
                            .font(.callout)
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text("Live preview · 1.1s pause ke baad send aur mic pause hoga")
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(10)
            .background(Color.indigo.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
            .accessibilityElement(children: .combine)
        }
    }
}

private struct CameraControls: View {
    @ObservedObject var camera: CameraContext
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Button {
                    if camera.active { camera.stop() }
                    else { Task { await camera.start() } }
                } label: {
                    Label(camera.active ? "Stop camera" : "Video context", systemImage: camera.active ? "video.slash" : "video")
                }.buttonStyle(.borderless).font(.caption)
                if camera.active { Text("Frame har message ke saath jayega.").font(.caption2).foregroundStyle(.secondary) }
            }
            if let frame = camera.frame, camera.active {
                Image(nsImage: frame).resizable().scaledToFit().frame(height: 75)
                    .clipShape(RoundedRectangle(cornerRadius: 7))
            }
            if !camera.error.isEmpty { Text(camera.error).font(.caption).foregroundStyle(.red) }
        }
    }
}

private struct ChatMessageContent: View {
    let content: String
    private struct Report: Decodable {
        let summary: String
        let findings: [Finding]
        let positives: [String]?
    }
    private struct Finding: Decodable {
        let severity: String?
        let location: String?
        let issue: String
        let recommendation: String
    }
    var body: some View {
        if let report = try? JSONDecoder().decode(Report.self, from: Data(content.utf8)) {
            VStack(alignment: .leading, spacing: 8) {
                Text("Layout Review").font(.headline)
                Text(report.summary)
                ForEach(Array(report.findings.enumerated()), id: \.offset) { _, finding in
                    VStack(alignment: .leading, spacing: 4) {
                        Text([finding.severity, finding.location].compactMap { $0 }.joined(separator: " · ")).font(.caption.bold())
                        Text(finding.issue)
                        Text("Fix: " + finding.recommendation).foregroundStyle(.secondary)
                    }.padding(8).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                }
                ForEach(report.positives ?? [], id: \.self) { Text("✓ " + $0).font(.caption) }
            }.textSelection(.enabled)
        } else { Text(content).textSelection(.enabled) }
    }
}

private struct VoiceChatMicButton: View {
    @ObservedObject var voice: VoiceShortcut
    var body: some View {
        Button { voice.toggleVoice() } label: {
            Image(systemName: voice.active ? "mic.fill" : "mic")
                .font(.title3)
                .foregroundStyle(voice.active ? Color.green : Color.indigo)
        }
        .buttonStyle(.plain).pointerCursor()
        .help(voice.active ? "Stop voice" : "Start voice")
        .accessibilityLabel(voice.active ? "Stop voice" : "Start voice")
    }
}
