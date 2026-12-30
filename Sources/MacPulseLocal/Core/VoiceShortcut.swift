import AppKit
import AVFoundation
import Carbon
import Combine
import os

private let voiceLog = Logger(subsystem: "com.macpulse.local", category: "voice")

@MainActor
final class VoiceShortcut: ObservableObject {
    private var hotKeys: [ShortcutAction: EventHotKeyRef] = [:]
    @Published private(set) var bindings: [ShortcutAction: ShortcutBinding] = [:]
    @Published private(set) var registrationErrors: Set<ShortcutAction> = []
    private var handler: EventHandlerRef?
    private var recorder: MicrophoneCapture?
    private var escapeKey: EventHotKeyRef?
    private var meterTimer: Timer?
    private var starting = false
    private var suppressed = false
    private var firstSpeech: Date?
    private var lastSpeech: Date?
    private var segmentStart = Date()
    private var sessionID = UUID()
    private var pending: [(URL, UUID)] = []
    private var processing = false
    private var previewTask: Task<String?, Never>?
    private var previewSpeech: Date?
    private var previewID = UUID()
    private var previewBusy = false
    private var lastPreviewAttempt = Date.distantPast
    @Published private(set) var speechDetected = false
    @Published private(set) var liveTranscript = ""
    @Published private(set) var active = false
    @Published private(set) var isProcessing = false
    @Published private(set) var isPaused = false
    @Published private(set) var lastTranscriptionMS: Int?
    @Published private(set) var inputLevelDB: Double = -160
    @Published private(set) var micSilentWarning = false
    private var maxLevelInSegment: Double = -160
    private var lastLevelLog = Date.distantPast
    private var consecutiveSpeechFrames = 0
    private var noiseFloor: Double = -80
    @Published private(set) var effectiveThreshold: Double = -42
    let silenceDelay: TimeInterval = 1.1
    let maxSegmentDuration: TimeInterval = 15
    var onTranscript: ((String, String?) -> Void)?
    var onStatus: ((String) -> Void)?
    var onRewrite: (() -> Void)?
    var onChat: (() -> Void)?
    var onScreenshot: (() -> Void)?
    var onAreaScreenshot: (() -> Void)?
    var onClipboard: (() -> Void)?
    var onListening: ((Bool) -> Void)?
    var onProcessing: ((Bool) -> Void)?

    init() {
        for action in ShortcutAction.allCases {
            let saved = UserDefaults.standard.data(forKey: "shortcut." + action.rawValue)
                .flatMap { try? JSONDecoder().decode(ShortcutBinding.self, from: $0) }
            bindings[action] = saved ?? action.defaultBinding
        }
    }

    func register() {
        guard handler == nil else { return }
        var types = [EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)),
                     EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyReleased))]
        let pointer = Unmanaged.passUnretained(self).toOpaque()
        let result = InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let event, let userData else { return OSStatus(eventNotHandledErr) }
            let kind = GetEventKind(event)
            var keyID = EventHotKeyID()
            let status = GetEventParameter(event, OSType(kEventParamDirectObject), OSType(typeEventHotKeyID), nil,
                                           MemoryLayout<EventHotKeyID>.size, nil, &keyID)
            guard status == noErr, keyID.signature == 0x4D50564B else { return OSStatus(eventNotHandledErr) }
            let service = Unmanaged<VoiceShortcut>.fromOpaque(userData).takeUnretainedValue()
            let key = keyID.id
            Task { @MainActor in
                if key == 7 {
                    if kind == UInt32(kEventHotKeyPressed) { service.onAreaScreenshot?() }
                } else if key == 6 {
                    if kind == UInt32(kEventHotKeyPressed) { service.onClipboard?() }
                } else if key == 5 {
                    if kind == UInt32(kEventHotKeyPressed) { service.onScreenshot?() }
                } else if key == 4 {
                    if kind == UInt32(kEventHotKeyPressed) { service.stop(cancel: true) }
                } else if key == 3 {
                    if kind == UInt32(kEventHotKeyPressed) { service.onChat?() }
                } else if key == 2 {
                    if kind == UInt32(kEventHotKeyPressed) { service.onRewrite?() }
                } else if key == 1 && kind == UInt32(kEventHotKeyPressed) {
                    service.toggle()
                }
            }
            return noErr
        }, 2, &types, pointer, &handler)
        guard result == noErr else { onStatus?("Voice shortcut register nahi hua."); return }
        for action in ShortcutAction.allCases {
            if !registerKey(action, binding: bindings[action] ?? action.defaultBinding) {
                registrationErrors.insert(action)
                onStatus?("\(action.title) shortcut unavailable.")
            }
        }
    }

    func warmSpeech() {
        guard let script = Bundle.main.url(forResource: "transcribe", withExtension: "py") else { return }
        let backend = SpeechModelManager.activeBackend()
        Task {
            await WhisperTranscriber.shared.warm(
                python: backend.python,
                script: script,
                model: backend.modelPath,
                backend: backend.backend
            )
        }
    }

    private func registerKey(_ action: ShortcutAction, binding: ShortcutBinding) -> Bool {
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: 0x4D50564B, id: action.id)
        guard RegisterEventHotKey(binding.keyCode, binding.modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr,
              let ref else { return false }
        hotKeys[action] = ref
        return true
    }

    func update(_ action: ShortcutAction, to binding: ShortcutBinding) -> String? {
        guard !active && !starting else { return "Voice mode stop karke shortcut change karein." }
        if ShortcutAction.allCases.contains(where: { $0 != action && bindings[$0] == binding }) {
            return "Ye shortcut kisi aur MacPulse action ke liye set hai."
        }
        let previous = bindings[action] ?? action.defaultBinding
        if let ref = hotKeys.removeValue(forKey: action) { UnregisterEventHotKey(ref) }
        guard registerKey(action, binding: binding) else {
            if registerKey(action, binding: previous) { registrationErrors.remove(action) }
            else { registrationErrors.insert(action) }
            return "Ye shortcut macOS ya kisi aur app ne le rakha hai. Dusra choose karein."
        }
        bindings[action] = binding
        registrationErrors.remove(action)
        if let data = try? JSONEncoder().encode(binding) {
            UserDefaults.standard.set(data, forKey: "shortcut." + action.rawValue)
        }
        return nil
    }

    func binding(for action: ShortcutAction) -> ShortcutBinding {
        bindings[action] ?? action.defaultBinding
    }

    func suspendForRecording() {
        for ref in hotKeys.values { UnregisterEventHotKey(ref) }
        hotKeys.removeAll()
    }

    func resumeAfterRecording() {
        registrationErrors.removeAll()
        for action in ShortcutAction.allCases where hotKeys[action] == nil {
            if !registerKey(action, binding: binding(for: action)) { registrationErrors.insert(action) }
        }
    }

    func resetBindings() {
        suspendForRecording()
        for action in ShortcutAction.allCases {
            bindings[action] = action.defaultBinding
            UserDefaults.standard.removeObject(forKey: "shortcut." + action.rawValue)
        }
        resumeAfterRecording()
    }

    func toggleVoice() { toggle() }

    private func toggle() {
        if active || starting { stop(cancel: true); return }
        starting = true
        sessionID = UUID()
        let id = sessionID
        Task { @MainActor in
            let allowed = await AVCaptureDevice.requestAccess(for: .audio)
            guard starting, sessionID == id else { return }
            starting = false
            guard allowed else { onStatus?("Microphone permission required hai."); return }
            active = true
            warmSpeech()
            let escapeID = EventHotKeyID(signature: 0x4D50564B, id: 4)
            _ = RegisterEventHotKey(UInt32(kVK_Escape), 0, escapeID, GetApplicationEventTarget(), 0, &escapeKey)
            if !suppressed { startSegment() }
            guard active else { return }
            onListening?(true)
            onStatus?("Continuous voice on · 1.1 sec pause par send · Esc to stop")
        }
    }

    private func startSegment() {
        guard active, !suppressed else { return }
        do {
            let audio = MicrophoneCapture()
            try audio.start()
            recorder = audio
            segmentStart = Date()
            firstSpeech = nil
            lastSpeech = nil
            inputLevelDB = -160
            maxLevelInSegment = -160
            micSilentWarning = false
            lastLevelLog = .distantPast
            consecutiveSpeechFrames = 0
            voiceLog.info("Native microphone capture started")
            meterTimer?.invalidate()
            let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor in self?.checkSilence() }
            }
            RunLoop.main.add(timer, forMode: .common)
            meterTimer = timer
        } catch {
            stop(cancel: true)
            onStatus?("Microphone recording start nahi hui.")
        }
    }

    private func checkSilence() {
        guard active, !suppressed, let recorder else { return }
        let now = Date()
        let (avg, peak, bufferReady) = recorder.meter()
        inputLevelDB = avg
        if avg > maxLevelInSegment { maxLevelInSegment = avg }
        let manualThreshold = UserDefaults.standard.object(forKey: "speechThreshold") as? Double ?? -42
        // Estimate room noise while idle, then adapt the gate to quiet microphones.
        if firstSpeech == nil && avg < noiseFloor + 8 && avg > -150 {
            noiseFloor = 0.95 * noiseFloor + 0.05 * avg
        }
        let threshold = UserDefaults.standard.object(forKey: "autoMicSensitivity") as? Bool ?? true
            ? min(manualThreshold, max(-44, noiseFloor + 16)) : manualThreshold
        effectiveThreshold = threshold
        // While speech is active, require ongoing audio to stay reasonably close to the
        // speaker's near-field level so quieter distant voices don't block the pause timer.
        let endGate = firstSpeech == nil
            ? threshold
            : min(-36, max(threshold, min(-22, maxLevelInSegment) - 16))
        let elapsed = now.timeIntervalSince(segmentStart)
        if elapsed >= 2.0 && (!bufferReady || maxLevelInSegment <= -100) {
            if !micSilentWarning {
                micSilentWarning = true
                onStatus?("Mic se audio nahi aa raha (silent). System Settings → Microphone check karein.")
                voiceLog.error("Mic silent after \(elapsed, format: .fixed(precision: 1))s: avg=\(avg, format: .fixed(precision: 1)) peak=\(peak, format: .fixed(precision: 1))")
            }
        } else if micSilentWarning && avg > -90 {
            micSilentWarning = false
            onStatus?("Continuous voice on · 1.1 sec pause par send · Esc to stop")
        }
        if now.timeIntervalSince(lastLevelLog) >= 2.0 {
            lastLevelLog = now
            voiceLog.info("Meter: avg=\(avg, format: .fixed(precision: 1))dB peak=\(peak, format: .fixed(precision: 1))dB threshold=\(threshold, format: .fixed(precision: 1))dB speech=\(self.firstSpeech != nil)")
        }
        if avg > endGate {
            consecutiveSpeechFrames += 1
            // Require at least 2 consecutive frames (~0.2s) so brief clicks/noise spikes
            // do not keep resetting the silence timer indefinitely.
            if consecutiveSpeechFrames >= 2 {
                if firstSpeech == nil {
                    firstSpeech = now
                    voiceLog.info("Speech detected: avg=\(avg, format: .fixed(precision: 1))dB peak=\(peak, format: .fixed(precision: 1))dB")
                }
                lastSpeech = now
                if !speechDetected { speechDetected = true }
            }
        } else {
            consecutiveSpeechFrames = 0
        }
        if let lastSpeech {
            if now.timeIntervalSince(lastSpeech) >= 0.8, speechDetected { speechDetected = false }
            if !previewBusy, let firstSpeech, lastSpeech.timeIntervalSince(firstSpeech) >= 0.15,
               now.timeIntervalSince(firstSpeech) >= 0.8,
               now.timeIntervalSince(lastPreviewAttempt) >= 0.7,
               previewSpeech.map({ lastSpeech.timeIntervalSince($0) >= 1.2 }) ?? true,
               let snapshot = recorder.snapshot() {
                lastPreviewAttempt = now
                let token = UUID()
                previewID = token
                previewSpeech = lastSpeech
                previewBusy = true
                previewTask = Task { @MainActor in
                    defer { try? FileManager.default.removeItem(at: snapshot) }
                    if await WhisperTranscriber.shared.isBusy() {
                        if previewID == token { previewBusy = false }
                        return nil
                    }
                    if SpeakerVerifier.shared.mode == .enrolled && !SpeakerVerifier.shared.verify(audioURL: snapshot, report: false).accepted {
                        if previewID == token { previewBusy = false; liveTranscript = "" }
                        return nil
                    }
                    let outcome = await transcribe(snapshot, preview: true)
                    if previewID == token {
                        previewBusy = false
                        if case .success(let text) = outcome, !text.isEmpty { liveTranscript = text }
                    }
                    if case .success(let text) = outcome { return text }
                    return nil
                }
            }
        }
        if let lastSpeech, now.timeIntervalSince(lastSpeech) >= silenceDelay {
            // Stop listening while transcribing, thinking, and speaking the reply.
            // Listening resumes automatically via resumeListeningIfReady() once done.
            finishSegment(send: true)
        } else if now.timeIntervalSince(segmentStart) >= maxSegmentDuration {
            if firstSpeech != nil {
                finishSegment(send: true)
            } else {
                finishSegment(send: false)
                resumeListeningIfReady()
            }
        }
    }

    private func finishSegment(send: Bool) {
        meterTimer?.invalidate()
        meterTimer = nil
        speechDetected = false
        micSilentWarning = false
        inputLevelDB = -160
        consecutiveSpeechFrames = 0
        guard let recorder else { return }
        recorder.stop()
        self.recorder = nil
        let url = send ? recorder.snapshot() : nil
        // consecutiveSpeechFrames >= 2 already required ~0.2s of speech above threshold,
        // so accept short single-word commands ("mute", "time", "stop") too.
        let hasSpeech = firstSpeech != nil
        previewTask?.cancel()
        previewTask = nil
        previewSpeech = nil
        previewBusy = false
        previewID = UUID()
        liveTranscript = ""
        firstSpeech = nil
        lastSpeech = nil
        guard send, hasSpeech, let url else {
            if let url { try? FileManager.default.removeItem(at: url) }
            return
        }
        pending.append((url, sessionID))
        processNext()
    }

    func setPlaybackSuppressed(_ value: Bool) {
        guard suppressed != value else { return }
        suppressed = value
        isPaused = value
        guard active else { return }
        if value {
            finishSegment(send: false)
        } else {
            resumeListeningIfReady()
        }
    }

    private func resumeListeningIfReady() {
        guard active, !suppressed, !processing, pending.isEmpty, recorder == nil else { return }
        startSegment()
        onStatus?("Listening · 1.1 sec pause par send · Esc to stop")
    }

    func stopVoice() { if active || starting { stop(cancel: true) } }

    private func transcribe(_ audio: URL, preview: Bool = false, languageOverride: String? = nil) async -> Result<String, Error> {
        guard let script = Bundle.main.url(forResource: "transcribe", withExtension: "py") else {
            voiceLog.error("transcribe.py missing from app bundle")
            return .failure(TranscriberError.workerFailed("transcribe.py missing from app bundle"))
        }
        let backend = SpeechModelManager.activeBackend()
        let language = languageOverride ?? UserDefaults.standard.string(forKey: "speechLanguage") ?? "hinglish"
        let started = Date()
        do {
            let text = try await WhisperTranscriber.shared.transcribe(
                python: backend.python,
                script: script,
                model: backend.modelPath,
                backend: backend.backend,
                audio: audio,
                language: language,
                preview: preview
            )
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            lastTranscriptionMS = ms
            voiceLog.info("Transcribed (\(backend.backend), preview=\(preview)) in \(ms)ms: chars=\(text.count)")
            return .success(text)
        } catch {
            voiceLog.error("Transcribe failed (\(backend.backend), preview=\(preview)): \(error.localizedDescription, privacy: .public)")
            return .failure(error)
        }
    }

    private func stop(cancel: Bool) {
        starting = false
        active = false
        suppressed = false
        isPaused = false
        if cancel {
            sessionID = UUID()
            for (url, _) in pending { try? FileManager.default.removeItem(at: url) }
            pending.removeAll()
        }
        finishSegment(send: !cancel)
        if cancel {
            processing = false
            isProcessing = false
        }
        if let escapeKey { UnregisterEventHotKey(escapeKey); self.escapeKey = nil }
        onListening?(false)
        onStatus?("Continuous voice off.")
    }

    private func processNext() {
        guard !processing, !pending.isEmpty else { return }
        let (audio, id) = pending.removeFirst()
        processing = true
        isProcessing = true
        onProcessing?(true)
        onStatus?("आवाज़ verify और transcribe हो रही है…")
        Task { @MainActor in
            defer {
                processing = false
                isProcessing = false
                onProcessing?(false)
                try? FileManager.default.removeItem(at: audio)
                if !pending.isEmpty {
                    processNext()
                } else {
                    resumeListeningIfReady()
                }
            }
            let verification = SpeakerVerifier.shared.verify(audioURL: audio)
            guard id == sessionID else { return }
            guard verification.accepted else {
                let pct = Int((verification.score * 100).rounded())
                let req = Int((SpeakerVerifier.shared.threshold * 100).rounded())
                voiceLog.info("Speaker rejected: score=\(verification.score, format: .fixed(precision: 2)) reason=\(verification.reason ?? "", privacy: .public)")
                onStatus?("Doosri awaaz detect hui (\(pct)% < \(req)%) — command ignore kiya.")
                return
            }
            let outcome = await transcribe(audio)
            guard id == sessionID else { return }
            let text: String
            switch outcome {
            case .success(let value):
                text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            case .failure(let error):
                onStatus?("Voice error: \(error.localizedDescription)")
                return
            }
            guard !text.isEmpty else {
                onStatus?("आवाज़ साफ़ सुनाई नहीं दी। कृपया फिर से बोलें।")
                return
            }
            guard id == sessionID else { return }
            onStatus?("Soch raha hoon…")
            onTranscript?(text, nil)
        }
    }
}
