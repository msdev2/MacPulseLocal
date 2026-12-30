import SwiftUI
import AppKit
import Combine

@MainActor
final class AppEnvironment: ObservableObject {
    static let shared = AppEnvironment()
    let floatingPanel = FloatingPanelController()
    let reminders: ReminderService
    let voice = VoiceShortcut()
    let voiceOutput = LocalVoiceOutput()
    let camera = CameraContext()
    let ollama: OllamaClient
    let permissions: Permissions
    let intentRouter: IntentRouter
    let integrations: LocalIntegrations

    @Published var statusMessage = "Ready"
    @Published private(set) var isListening = false
    @Published private(set) var isThinking = false
    private var thinkingJobs = 0
    @Published var bubbleMenuVisible = false
    @Published var previewImage: Data?
    @Published var latestReply: ChatMessage?
    @Published var latestVoiceTranscript: ChatMessage?
    @Published var quickSuggestions: [String] = []
    @Published private(set) var chatCancelID = UUID()
    @Published var selectedSection = "dashboard"
    var openDashboard: (() -> Void)?
    var openWorkspace: ((String) -> Void)?
    let screenshotEditor = ScreenshotEditorController()
    let areaCapture = AreaCaptureController()
    let screenshots = ScreenshotHistory()
    let clipper = ClipboardManager()
    let clipboardPopup = ClipboardPopup()
    let selectionTools = SelectionToolsController()
    private var subscriptions = Set<AnyCancellable>()
    @Published var pendingScreenImage: NSImage?

    private var fallbackWorkspace: NSWindow?
    func openSection(_ section: String) {
        navigate(to: section)
        NSApp.activate(ignoringOtherApps: true)
        if let openWorkspace { openWorkspace(section) }
        else {
            if fallbackWorkspace == nil {
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1100, height: 760),
                                      styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                      backing: .buffered, defer: false)
                window.title = "MacPulse Local"
                window.isReleasedWhenClosed = false
                window.contentView = NSHostingView(rootView: MainWindowView(environment: self))
                window.center()
                fallbackWorkspace = window
            }
            fallbackWorkspace?.makeKeyAndOrderFront(nil)
        }
    }

    func sendToScreenAI(_ image: NSImage) {
        pendingScreenImage = image
        openSection("screen")
    }

    func editScreenshot(_ image: NSImage, apply: ((NSImage) -> Void)? = nil) {
        screenshotEditor.open(image, apply: apply, screenAI: { [weak self] in self?.sendToScreenAI($0) })
    }

    func navigate(to section: String) {
        selectedSection = section
    }

    func cancelChatRequest() { chatCancelID = UUID(); camera.stop() }

    func publish(_ message: String, image: Data? = nil) {
        statusMessage = message
        previewImage = image
        latestReply = ChatMessage(role: "assistant", content: message)
    }
    @Published var isWidgetVisible = false
    @Published private(set) var bubbleVisible = UserDefaults.standard.object(forKey: "bubbleVisible") as? Bool ?? true
    @Published private(set) var bubbleImageData = UserDefaults.standard.data(forKey: "bubbleImageData")

    @Published var bubbleAnimated = UserDefaults.standard.object(forKey: "bubbleAnimated") as? Bool ?? false {
        didSet { UserDefaults.standard.set(bubbleAnimated, forKey: "bubbleAnimated") }
    }
    @Published private(set) var bubblePreset: BubblePreset = {
        let saved = BubblePreset(rawValue: UserDefaults.standard.string(forKey: "bubblePreset") ?? "")
        if let saved, saved != .pulse && saved != .equalizer { return saved }
        return UserDefaults.standard.data(forKey: "bubbleImageData") == nil ? .cat : .custom
    }()

    func setBubblePreset(_ preset: BubblePreset) {
        bubblePreset = preset
        UserDefaults.standard.set(preset.rawValue, forKey: "bubblePreset")
    }

    func setBubbleImage(_ data: Data?) {
        bubbleImageData = data
        setBubblePreset(data == nil ? .cat : .custom)
        if let data { UserDefaults.standard.set(data, forKey: "bubbleImageData") }
        else { UserDefaults.standard.removeObject(forKey: "bubbleImageData") }
    }
    private var didStart = false
    func beginThinking() { thinkingJobs += 1; isThinking = true }
    func endThinking() { thinkingJobs = max(0, thinkingJobs - 1); isThinking = thinkingJobs > 0 }
    private var voiceQueue: [(String, String?, UUID)] = []
    private var handlingVoice = false
    private var voiceTask: Task<Void, Never>?
    private var voiceHistory: [ChatMessage] = []
    private var chatSpeaking = false
    private var reminderSpeaking = false
    private func updatePlaybackSuppression() {
        voice.setPlaybackSuppressed(handlingVoice || chatSpeaking || reminderSpeaking)
    }

    func start() {
        guard !didStart else { return }
        didStart = true
        SpeechModelManager.migrateRecognitionSettings()
        if let old = UserDefaults.standard.string(forKey: "speechVoice"), old == "Lekha" || old == "Rishi" {
            UserDefaults.standard.set(ReplyVoice.piperFast, forKey: "speechVoice")
        }
        if !UserDefaults.standard.bool(forKey: "fastReplyVoiceMigration") && ReplyVoice.hasPiper() {
            UserDefaults.standard.set(ReplyVoice.piperFast, forKey: "speechVoice")
            UserDefaults.standard.set(true, forKey: "fastReplyVoiceMigration")
        }
        if !UserDefaults.standard.bool(forKey: "liveDriveModeMigration") && UserDefaults.standard.bool(forKey: "allowAgentDrive") {
            UserDefaults.standard.set(AgentMode.drive.rawValue, forKey: "agentMode")
            UserDefaults.standard.set(true, forKey: "liveDriveModeMigration")
        }
        LocalMCPServer.shared.configure(router: intentRouter, integrations: integrations)
        reminders.start()
        reminders.onNudge = { [weak self] text in self?.floatingPanel.showNudge(text) }
        voice.onStatus = { [weak self] in self?.statusMessage = $0 }
        voice.onProcessing = { [weak self] processing in
            if processing { self?.beginThinking() } else { self?.endThinking() }
        }
        voice.onListening = { [weak self] listening in
            self?.isListening = listening
            if listening, let self {
                self.floatingPanel.showChat(environment: self)
                Task { _ = try? await self.ollama.fastGenerate("", warm: true) }
            }
            if !listening {
                self?.voiceOutput.stop()
                // Finish commands already accepted before the microphone was stopped.
            }
        }
        voiceOutput.onPlaybackChanged = { [weak self] in
            self?.chatSpeaking = $0
            self?.updatePlaybackSuppression()
        }
        reminders.onPlaybackChanged = { [weak self] in
            self?.reminderSpeaking = $0
            self?.updatePlaybackSuppression()
        }
        reminders.onVoiceError = { [weak self] in self?.statusMessage = "आवाज़ उपलब्ध नहीं: " + $0 }
        voiceOutput.onWarning = { [weak self] message in
            self?.statusMessage = message
        }
        voiceOutput.onError = { [weak self] message in
            self?.publish("Voice playback नहीं हो पाया। Settings में reply voice और Mac का audio output check करें।")
            self?.statusMessage = "Voice playback: " + message
        }
        voice.onClipboard = { [weak self] in
            guard let self else { return }
            self.clipboardPopup.show(self.clipper)
        }
        voice.onAreaScreenshot = { [weak self] in
            guard let self else { return }
            self.areaCapture.start(integrations: self.integrations, completion: { [weak self] image in
                guard let self else { return }
                let captured = NSImage(cgImage: image, size: .zero)
                self.screenshots.add(captured)
                self.editScreenshot(captured)
            }, failure: { [weak self] message in self?.floatingPanel.showNudge(message) })
        }
        voice.onScreenshot = { [weak self] in
            guard let self else { return }
            Task { @MainActor in
                do {
                    let image = try await self.integrations.captureCurrentScreenWithScroll()
                    let captured = NSImage(cgImage: image, size: .zero)
                    self.screenshots.add(captured)
                    self.editScreenshot(captured)
                    self.statusMessage = "Screenshot editor open hai."
                } catch {
                    self.statusMessage = error.localizedDescription
                    self.floatingPanel.showNudge(self.statusMessage)
                }
            }
        }
        voice.onChat = { [weak self] in
            guard let self else { return }
            self.floatingPanel.toggle(environment: self)
        }
        voice.onRewrite = { [weak self] in
            guard let self else { return }
            self.floatingPanel.rewriteSelection(environment: self)
        }
        voice.onTranscript = { [weak self] text, alternate in
            guard let self else { return }
            let message = ChatMessage(role: "user", content: text)
            self.latestVoiceTranscript = message
            self.voiceQueue.append((text, alternate, message.id))
            self.processVoiceQueue()
        }
        selectionTools.start(environment: self)
        voice.register()
        voice.warmSpeech()
        if bubbleVisible { floatingPanel.showBubble(environment: self) }
    }

    private func processVoiceQueue() {
        guard !handlingVoice, !voiceQueue.isEmpty else { return }
        let (rawText, _, messageID) = voiceQueue.removeFirst()
        handlingVoice = true
        updatePlaybackSuppression()
        beginThinking()
        statusMessage = "Voice command samajh raha hoon…"
        voiceTask = Task { @MainActor in
            defer {
                handlingVoice = false
                endThinking()
                updatePlaybackSuppression()
                processVoiceQueue()
            }
            let text = rawText
            var chatText = rawText
            guard !Task.isCancelled else { return }
                do {
                    if let frame = self.camera.snapshot() {
                        let user = ChatMessage(role: "user", content: text, images: [frame.base64EncodedString()])
                        let style = ChatMessage(role: "system", content: OllamaClient.hinglishStyle)
                        let answer = try await self.ollama.conversation([style] + self.voiceHistory + [user])
                        self.voiceHistory += [user, ChatMessage(role: "assistant", content: answer)]
                        self.publish(answer)
                        self.voiceOutput.speak(answer)
                    } else {
                        let result = try await self.intentRouter.route(text, history: self.voiceHistory, onTranscript: { refined in
                            chatText = refined
                            var message = ChatMessage(role: "user", content: refined)
                            message.id = messageID
                            self.latestVoiceTranscript = message
                        })
                        self.voiceHistory += [ChatMessage(role: "user", content: chatText),
                                              ChatMessage(role: "assistant", content: result.userMessage)]
                        let reply = OllamaClient.hindiEnglishText(result.userMessage)
                            ? result.userMessage
                            : "Reply में दूसरी language आ गई। कृपया फिर से पूछें।"
                        self.quickSuggestions = result.suggestions
                        self.publish(reply, image: result.imageData)
                        if result.imageData == nil { self.voiceOutput.speak(reply) }
                    }
                }
                catch { self.statusMessage = error.localizedDescription }
            if self.voiceHistory.count > 20 { self.voiceHistory = Array(self.voiceHistory.suffix(20)) }
        }
    }

    func setBubbleVisible(_ visible: Bool) {
        bubbleVisible = visible
        UserDefaults.standard.set(visible, forKey: "bubbleVisible")
        if visible { floatingPanel.showBubble(environment: self) }
        else { floatingPanel.hideBubble() }
    }

    init() {
        let ollama = OllamaClient()
        let reminders = ReminderService()
        let integrations = LocalIntegrations()
        reminders.generateIdea = { categories in
            let schema: [String: Any] = ["type": "object", "properties": [
                "title": ["type": "string"], "description": ["type": "string"]
            ], "required": ["title", "description"]]
            let prompt = OllamaClient.hinglishStyle + " Generate one short practical reminder idea. Categories: " +
                categories.map(\.rawValue).sorted().joined(separator: ", ") + ". Return title and description as JSON."
            let raw = try await ollama.structuredGenerate(prompt, schema: schema, modelOverride: ollama.selectedModel)
            struct Idea: Decodable { let title: String; let description: String }
            let idea = try JSONDecoder().decode(Idea.self, from: Data(raw.utf8))
            guard !idea.title.isEmpty else { throw OllamaError.invalidResponse }
            return (idea.title, idea.description)
        }
        self.ollama = ollama
        self.reminders = reminders
        self.permissions = Permissions()
        self.integrations = integrations
        self.intentRouter = IntentRouter(ollama: ollama, integrations: integrations, reminders: reminders)
        integrations.onScreenshotCaptured = { [weak self] image in self?.screenshots.add(image) }
        screenshots.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &subscriptions)
        clipper.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &subscriptions)
    }
}
