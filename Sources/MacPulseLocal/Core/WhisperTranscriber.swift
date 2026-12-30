import Foundation
import Darwin

enum TranscriberError: LocalizedError {
    case workerClosed
    case invalidResponse
    case workerFailed(String)

    var errorDescription: String? {
        switch self {
        case .workerClosed: "Speech worker बंद हो गया।"
        case .invalidResponse: "Speech worker से सही response नहीं मिला।"
        case .workerFailed(let message): message
        }
    }
}

// Keep a single local speech model loaded across utterances. Blocking pipe I/O
// stays on this actor, away from the UI and audio recorder.
actor WhisperTranscriber {
    static let shared = WhisperTranscriber()
    private var process: Process?
    private var input: FileHandle?
    private var output: FileHandle?
    private var buffer = Data()
    private var loadedKey = ""
    private var busy = false

    func isBusy() -> Bool { busy }

    private func line(timeout: TimeInterval) throws -> Data {
        guard let output else { throw TranscriberError.workerClosed }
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
            if ready < 0 && errno != EINTR { throw TranscriberError.workerClosed }
            if ready > 0 {
                var bytes = [UInt8](repeating: 0, count: 4096)
                let count = Darwin.read(fd, &bytes, bytes.count)
                guard count > 0 else { throw TranscriberError.workerClosed }
                buffer.append(contentsOf: bytes.prefix(count))
            }
        }
    }

    private func start(python: URL, script: URL, model: String, backend: String) throws {
        let key = "\(python.path)|\(script.path)|\(backend)|\(model)"
        if process?.isRunning == true && loadedKey == key { return }
        shutdown()
        let worker = Process(), stdin = Pipe(), stdout = Pipe()
        worker.executableURL = python
        worker.arguments = ["-u", script.path, model, backend]
        worker.environment = ProcessInfo.processInfo.environment.merging(["HF_HUB_DISABLE_TELEMETRY": "1"]) { _, new in new }
        worker.standardInput = stdin
        worker.standardOutput = stdout
        worker.standardError = FileHandle.nullDevice
        try worker.run()
        process = worker; input = stdin.fileHandleForWriting; output = stdout.fileHandleForReading
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        loadedKey = key
        let ready = try JSONSerialization.jsonObject(with: line(timeout: 90)) as? [String: Any]
        if let err = ready?["error"] as? String { throw TranscriberError.workerFailed(err) }
        guard ready?["ready"] as? Bool == true else { throw TranscriberError.invalidResponse }
    }

    func warm(python: URL, script: URL, model: String, backend: String) {
        guard !busy else { return }
        busy = true
        defer { busy = false }
        do { try start(python: python, script: script, model: model, backend: backend) }
        catch { shutdown() }
    }

    func transcribe(
        python: URL,
        script: URL,
        model: String,
        backend: String,
        audio: URL,
        language: String,
        preview: Bool = false
    ) throws -> String {
        busy = true
        defer { busy = false }
        do {
            try start(python: python, script: script, model: model, backend: backend)
            guard let input else { throw TranscriberError.workerClosed }
            let payload: [String: Any] = ["audio": audio.path, "language": language, "preview": preview]
            var request = try JSONSerialization.data(withJSONObject: payload)
            request.append(10)
            try input.write(contentsOf: request)
            let response = try JSONSerialization.jsonObject(with: line(timeout: 90)) as? [String: Any]
            if let errorMessage = response?["error"] as? String, !errorMessage.isEmpty {
                throw TranscriberError.workerFailed(errorMessage)
            }
            guard let text = response?["text"] as? String else { throw TranscriberError.invalidResponse }
            return text
        } catch let err as TranscriberError {
            if case .workerFailed = err {
                // Keep the warm worker alive for recoverable transcription errors.
                throw err
            }
            shutdown()
            throw err
        } catch {
            shutdown()
            throw error
        }
    }

    func shutdown() {
        try? input?.close()
        if process?.isRunning == true { process?.terminate() }
        process = nil; input = nil; output = nil; buffer = Data(); loadedKey = ""
    }
}
