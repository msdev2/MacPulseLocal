import AVFoundation
import CoreAudio
import Darwin
import Foundation
import SwiftUI
import AppKit

enum ReplyVoice {
    static let piperFast = "Piper Hindi (Fast)"
    static let systemInstant = "System Voice (Instant)"
    static let chatterboxFemale = "Chatterbox Hindi Female"
    static let chatterboxMale = "Chatterbox Hindi Male"

    static let allOptions = [piperFast, systemInstant, chatterboxFemale, chatterboxMale]

    static func current() -> String {
        let saved = UserDefaults.standard.string(forKey: "speechVoice") ?? piperFast
        return allOptions.contains(saved) ? saved : piperFast
    }

    static func hasPiper() -> Bool {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let py = home.appending(path: "Downloads/work/ai-video-bot/.toolchain_venv/bin/python")
        let model = home.appending(path: "Downloads/work/ai-video-bot/.toolchain_models/piper/hi_IN-pratham-medium.onnx")
        return FileManager.default.fileExists(atPath: py.path) && FileManager.default.fileExists(atPath: model.path)
    }

    static func isOutputMuted() -> Bool {
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var deviceAddr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &deviceAddr, 0, nil, &size, &deviceID) == noErr,
              deviceID != kAudioObjectUnknown else {
            return false
        }
        var muted: UInt32 = 0
        var muteSize = UInt32(MemoryLayout<UInt32>.size)
        var muteAddr = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceID, &muteAddr),
              AudioObjectGetPropertyData(deviceID, &muteAddr, 0, nil, &muteSize, &muted) == noErr else {
            return false
        }
        return muted != 0
    }
}

private actor SpeechRenderer {
    static let shared = SpeechRenderer()
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var buffer = Data()
    private var loadedMode = ""
    private var generation = UUID()

    private func readLine(timeout: TimeInterval) throws -> Data {
        guard let output else { throw CocoaError(.fileReadUnknown) }
        let fd = output.fileDescriptor
        let deadline = Date().addingTimeInterval(timeout)
        while true {
            if let newline = buffer.firstIndex(of: 10) {
                let line = Data(buffer[..<newline])
                buffer.removeSubrange(...newline)
                return line
            }
            guard Date() < deadline, buffer.count < 1_000_000 else { throw URLError(.timedOut) }
            var descriptor = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let ready = poll(&descriptor, 1, 250)
            if ready < 0 && errno != EINTR { throw CocoaError(.fileReadUnknown) }
            if ready > 0 {
                var bytes = [UInt8](repeating: 0, count: 4096)
                let count = Darwin.read(fd, &bytes, bytes.count)
                guard count > 0 else { throw CocoaError(.fileReadCorruptFile) }
                buffer.append(contentsOf: bytes.prefix(count))
            }
        }
    }

    private func startPiper() throws {
        if process?.isRunning == true && loadedMode == "piper" { return }
        shutdown()
        guard let script = Bundle.main.url(forResource: "piper_voice", withExtension: "py") else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let root = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Downloads/work/ai-video-bot")
        let model = root.appending(path: ".toolchain_models/piper/hi_IN-pratham-medium.onnx")
        let worker = Process()
        let stdin = Pipe(), stdout = Pipe()
        worker.executableURL = root.appending(path: ".toolchain_venv/bin/python")
        worker.arguments = ["-u", script.path, model.path]
        worker.standardInput = stdin
        worker.standardOutput = stdout
        worker.standardError = FileHandle.nullDevice
        try worker.run()
        process = worker
        input = stdin.fileHandleForWriting
        output = stdout.fileHandleForReading
        loadedMode = "piper"
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        let ready = try JSONSerialization.jsonObject(with: readLine(timeout: 30)) as? [String: Any]
        guard ready?["ready"] as? Bool == true else {
            shutdown()
            throw NSError(domain: "MacPulseSpeech", code: 2, userInfo: [
                NSLocalizedDescriptionKey: "Piper voice worker start नहीं हुआ।"
            ])
        }
    }

    private func startChatterbox() throws {
        if process?.isRunning == true && loadedMode == "chatterbox" { return }
        shutdown()
        guard let script = Bundle.main.url(forResource: "studio_voice", withExtension: "py") else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        let root = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Downloads/work/ai-cartoon-studio")
        let worker = Process()
        let stdin = Pipe(), stdout = Pipe()
        worker.executableURL = root.appending(path: ".venv-voice-reference/bin/python")
        worker.arguments = ["-u", script.path, root.path]
        worker.environment = ProcessInfo.processInfo.environment.merging([
            "HF_HUB_OFFLINE": "1", "HF_HUB_DISABLE_TELEMETRY": "1"
        ]) { _, new in new }
        worker.standardInput = stdin
        worker.standardOutput = stdout
        worker.standardError = FileHandle.nullDevice
        try worker.run()
        process = worker
        input = stdin.fileHandleForWriting
        output = stdout.fileHandleForReading
        loadedMode = "chatterbox"
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    }

    func render(text: String, voice: String, destination: URL) throws {
        let isPiper = (voice == ReplyVoice.piperFast)
        if isPiper { try startPiper() } else { try startChatterbox() }
        guard let input, output != nil else { throw CocoaError(.fileReadUnknown) }
        generation = UUID()
        let id = generation
        let payload: [String: Any] = isPiper
            ? ["text": text, "output": destination.path]
            : ["text": text, "voice": voice, "output": destination.path,
               "language": UserDefaults.standard.string(forKey: "speechLanguage") ?? "hinglish"]
        var request = try JSONSerialization.data(withJSONObject: payload)
        request.append(10)
        do {
            try input.write(contentsOf: request)
            let line = try readLine(timeout: isPiper ? 20 : 180)
            guard let response = try JSONSerialization.jsonObject(with: line) as? [String: Any],
                  response["ok"] as? Bool == true else {
                let errText = (try? JSONSerialization.jsonObject(with: line) as? [String: Any])?["error"] as? String
                throw NSError(domain: "MacPulseSpeech", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: errText ?? "Voice तैयार नहीं हुई।"
                ])
            }
        } catch {
            shutdown()
            throw error
        }
        Task {
            try? await Task.sleep(for: .seconds(600))
            self.shutdownIfIdle(id)
        }
    }

    func warm() {
        let voice = ReplyVoice.current()
        if voice == ReplyVoice.systemInstant { return }
        if voice == ReplyVoice.piperFast {
            if process?.isRunning == true && loadedMode == "piper" { return }
            try? startPiper()
            return
        }
        if process?.isRunning == true && loadedMode == "chatterbox" { return }
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: file) }
        try? render(text: "Ready.", voice: voice, destination: file)
    }

    private func shutdownIfIdle(_ id: UUID) {
        if generation == id { shutdown() }
    }
    private func shutdown() {
        try? input?.close()
        if process?.isRunning == true { process?.terminate() }
        process = nil; input = nil; output = nil; buffer = Data(); loadedMode = ""
    }
}

private struct VoiceLoadingView: View {
    var body: some View {
        HStack(spacing: 9) {
            ProgressView().controlSize(.small)
            Text("Preparing voice…").font(.system(size: 12, weight: .medium))
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
    }
}

@MainActor
final class LocalVoiceOutput: NSObject, AVSpeechSynthesizerDelegate {
    private let synthesizer = AVSpeechSynthesizer()
    private var currentUtterance: AVSpeechUtterance?

    override init() {
        super.init()
        synthesizer.delegate = self
        Task(priority: .background) {
            try? await Task.sleep(for: .seconds(1))
            await SpeechRenderer.shared.warm()
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in
            guard self.currentUtterance === utterance else { return }
            self.currentUtterance = nil
            self.onPlaybackChanged?(false)
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        Task { @MainActor in
            guard self.currentUtterance === utterance else { return }
            self.currentUtterance = nil
            self.onPlaybackChanged?(false)
        }
    }

    private func speakSystem(_ text: String) {
        let hasHindi = text.unicodeScalars.contains { (0x0900...0x097F).contains($0.value) }
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = hasHindi
            ? (AVSpeechSynthesisVoice(language: "hi-IN") ?? AVSpeechSynthesisVoice(language: "en-IN"))
            : (AVSpeechSynthesisVoice(language: "en-IN") ?? AVSpeechSynthesisVoice(language: "en-US"))
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.02
        currentUtterance = utterance
        synthesizer.speak(utterance)
    }

    private var loadingPanel: NSPanel?
    private func showLoading() {
        let panel: NSPanel
        if let loadingPanel { panel = loadingPanel } else {
            panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 160, height: 38),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            panel.isOpaque = false; panel.backgroundColor = .clear
            panel.hasShadow = true; panel.level = .statusBar
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.isReleasedWhenClosed = false
            panel.contentView = NSHostingView(rootView: VoiceLoadingView())
            loadingPanel = panel
        }
        if let area = NSScreen.main?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: area.midX - 80, y: area.maxY - 52))
        }
        panel.orderFrontRegardless()
    }
    private func hideLoading() { loadingPanel?.orderOut(nil) }
    private var player: AVAudioPlayer?
    private var task: Task<Void, Never>?
    private var loadingTimer: Task<Void, Never>?
    private var generation = UUID()
    var playbackID: UUID { generation }
    var onPlaybackChanged: ((Bool) -> Void)?
    var onError: ((String) -> Void)?
    var onWarning: ((String) -> Void)?

    func warm() {
        Task(priority: .utility) { await SpeechRenderer.shared.warm() }
    }

    func stop() {
        stopInternal(notify: true)
    }

    private func stopInternal(notify: Bool) {
        generation = UUID()
        task?.cancel()
        loadingTimer?.cancel()
        hideLoading()
        player?.stop()
        currentUtterance = nil
        synthesizer.stopSpeaking(at: .immediate)
        if notify { onPlaybackChanged?(false) }
    }

    func speak(_ text: String) {
        stopInternal(notify: false)
        let id = generation
        let clean = String(text.prefix(4000))
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "**", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            onPlaybackChanged?(false)
            return
        }

        if ReplyVoice.isOutputMuted() {
            onWarning?("Mac का audio output muted है। आवाज़ सुनने के लिए unmute करें।")
        }

        // Mark playback active immediately so the microphone stays paused while speaking.
        onPlaybackChanged?(true)

        let voice = ReplyVoice.current()
        if voice == ReplyVoice.systemInstant {
            speakSystem(clean)
            return
        }

        // Only show "Preparing voice…" if synthesis takes longer than 350 ms (keeps fast Piper quiet).
        loadingTimer = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled, self.generation == id else { return }
            self.showLoading()
        }

        task = Task { @MainActor in
            let temp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            var fellBackToSystem = false
            defer {
                loadingTimer?.cancel()
                try? FileManager.default.removeItem(at: temp)
                if generation == id && !fellBackToSystem {
                    hideLoading()
                    onPlaybackChanged?(false)
                }
            }
            do {
                try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
                let file = temp.appending(path: "speech.wav")
                try Task.checkCancellation()
                try await SpeechRenderer.shared.render(text: clean, voice: voice, destination: file)
                guard !Task.isCancelled, generation == id else { return }
                loadingTimer?.cancel()
                hideLoading()
                player = try AVAudioPlayer(contentsOf: file)
                guard player?.play() == true else { throw CocoaError(.fileReadUnknown) }
                while player?.isPlaying == true && !Task.isCancelled {
                    try await Task.sleep(for: .milliseconds(100))
                }
            } catch {
                guard generation == id, !Task.isCancelled else { return }
                loadingTimer?.cancel()
                hideLoading()
                onWarning?("Voice fallback used: \(error.localizedDescription)")
                fellBackToSystem = true
                speakSystem(clean)
            }
        }
    }
}
