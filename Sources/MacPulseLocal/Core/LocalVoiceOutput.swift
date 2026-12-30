import AVFoundation
import Darwin
import Foundation
import SwiftUI
import AppKit

private actor SpeechRenderer {
    static let shared = SpeechRenderer()
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var buffer = Data()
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

    private func start() throws {
        if process?.isRunning == true { return }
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
    }

    func render(text: String, voice: String, destination: URL) throws {
        try start()
        guard let input, output != nil else { throw CocoaError(.fileReadUnknown) }
        generation = UUID()
        let id = generation
        var request = try JSONSerialization.data(withJSONObject: [
            "text": text, "voice": voice, "output": destination.path,
            "language": UserDefaults.standard.string(forKey: "speechLanguage") ?? "hinglish"
        ])
        request.append(10)
        do {
            try input.write(contentsOf: request)
            let line = try readLine(timeout: 180)
            guard let response = try JSONSerialization.jsonObject(with: line) as? [String: Any],
                  response["ok"] as? Bool == true else {
                throw NSError(domain: "MacPulseSpeech", code: 1, userInfo: [
                    NSLocalizedDescriptionKey: "Studio voice तैयार नहीं हुई।"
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
        guard process?.isRunning != true else { return }
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: file) }
        let voice = UserDefaults.standard.string(forKey: "speechVoice") ?? "Chatterbox Hindi Female"
        try? render(text: "Ready.", voice: voice, destination: file)
    }

    private func shutdownIfIdle(_ id: UUID) {
        if generation == id { shutdown() }
    }
    private func shutdown() {
        try? input?.close()
        if process?.isRunning == true { process?.terminate() }
        process = nil; input = nil; output = nil; buffer = Data()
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
            try? await Task.sleep(for: .seconds(4))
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

    private func speakSystem(_ text: String) {
        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: "hi-IN") ?? AVSpeechSynthesisVoice(language: "en-IN")
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate * 1.04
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
    private var generation = UUID()
    var playbackID: UUID { generation }
    var onPlaybackChanged: ((Bool) -> Void)?
    var onError: ((String) -> Void)?

    func stop() {
        stopInternal(notify: true)
    }

    private func stopInternal(notify: Bool) {
        generation = UUID()
        task?.cancel()
        hideLoading()
        player?.stop()
        currentUtterance = nil
        synthesizer.stopSpeaking(at: .immediate)
        if notify { onPlaybackChanged?(false) }
    }

    func speak(_ text: String) {
        stopInternal(notify: false)
        let id = generation
        // Mark playback active immediately so the microphone stays paused while TTS renders.
        onPlaybackChanged?(true)
        showLoading()
        let clean = String(text.prefix(4000)).replacingOccurrences(of: "`", with: "").replacingOccurrences(of: "**", with: "")
        // Chat and selection playback share the configured studio voice.
        task = Task { @MainActor in
            let temp = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
            defer {
                try? FileManager.default.removeItem(at: temp)
                if generation == id { hideLoading(); onPlaybackChanged?(false) }
            }
            do {
                try FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
                let file = temp.appending(path: "speech.wav")
                try Task.checkCancellation()
                let spoken = clean
                let voice = UserDefaults.standard.string(forKey: "speechVoice") ?? "Chatterbox Hindi Female"
                try await SpeechRenderer.shared.render(text: String(spoken.prefix(4000)), voice: voice, destination: file)
                guard !Task.isCancelled, generation == id else { return }
                player = try AVAudioPlayer(contentsOf: file)
                guard player?.play() == true else { throw CocoaError(.fileReadUnknown) }
                hideLoading()
                while player?.isPlaying == true && !Task.isCancelled {
                    try await Task.sleep(for: .milliseconds(150))
                }
            } catch {
                if generation == id && !Task.isCancelled { onError?(error.localizedDescription) }
            }
        }
    }
}
