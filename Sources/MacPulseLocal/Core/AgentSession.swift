import AppKit
import Combine

enum AgentMode: String, CaseIterable, Identifiable {
    case background, drive, dryRun, guide
    var id: String { rawValue }
    var title: String {
        switch self {
        case .background: "Background"
        case .drive: "Drive"
        case .dryRun: "Dry run"
        case .guide: "Guide"
        }
    }
    static var selected: Self {
        let mode = Self(rawValue: UserDefaults.standard.string(forKey: "agentMode") ?? "") ?? .background
        return mode == .drive && !UserDefaults.standard.bool(forKey: "allowAgentDrive") ? .background : mode
    }
}

struct AgentStepLog: Identifiable {
    let id = UUID()
    let date = Date()
    let message: String
}

@MainActor
final class AgentSession: ObservableObject {
    static let shared = AgentSession()
    static let eventTag: Int64 = 0x4D50554C
    @Published private(set) var active = false
    @Published private(set) var stopped = false
    @Published private(set) var steps: [AgentStepLog] = []
    @Published var confirming = false
    /// Suppresses self-cancellation while Drive mode smoothly warps the real cursor.
    var dispatchingMotion = false
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var lastEscape: Date?
    private var mode = AgentMode.background

    func begin(_ mode: AgentMode) -> Bool {
        guard !active else { return false }
        self.mode = mode
        active = true
        stopped = false
        confirming = false
        steps = []
        lastEscape = nil
        let mask: NSEvent.EventTypeMask = [.keyDown, .mouseMoved, .leftMouseDown, .rightMouseDown, .otherMouseDown]
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: mask) { [weak self] event in
            Task { @MainActor in self?.observe(event) }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: mask) { [weak self] event in
            MainActor.assumeIsolated { self?.observe(event) }
            return event
        }
        return true
    }

    private func observe(_ event: NSEvent) {
        guard active, !confirming, event.cgEvent?.getIntegerValueField(.eventSourceUserData) != Self.eventTag else { return }
        if event.type == .keyDown && event.keyCode == 53 {
            if let lastEscape, Date().timeIntervalSince(lastEscape) < 1 { stop() }
            lastEscape = Date()
        } else if (mode == .drive || mode == .dryRun) && !(dispatchingMotion && event.type == .mouseMoved) {
            stop()
        }
    }

    func record(_ message: String) { steps.append(AgentStepLog(message: message)) }
    static var timingLog: URL {
        let root = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return root.appending(path: "MacPulse Local/agent-timing.jsonl")
    }
    func recordTiming(action: String, capture: Double, model: Double, confirmation: Double, dispatch: Double, feedback: Double) {
        let url = Self.timingLog
        let entry: [String: Any] = [
            "time": ISO8601DateFormatter().string(from: Date()), "action": action,
            "capture_ms": capture * 1000, "model_ms": model * 1000, "confirmation_ms": confirmation * 1000,
            "dispatch_ms": dispatch * 1000, "feedback_ms": feedback * 1000
        ]
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > 1_000_000 {
                try? FileManager.default.removeItem(at: url)
            }
            if !FileManager.default.fileExists(atPath: url.path) { FileManager.default.createFile(atPath: url.path, contents: nil) }
            let file = try FileHandle(forWritingTo: url)
            defer { try? file.close() }
            try file.seekToEnd()
            var data = try JSONSerialization.data(withJSONObject: entry)
            data.append(10)
            try file.write(contentsOf: data)
        } catch { }
    }
    func stop() {
        stopped = true
        record("काम रोका गया।")
        CursorCompanion.shared.hide()
        ScreenAnnotations.shared.clear()
    }
    func end() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
        confirming = false
        dispatchingMotion = false
        active = false
    }
    func check() throws {
        try Task.checkCancellation()
        if stopped { throw CancellationError() }
    }
}
