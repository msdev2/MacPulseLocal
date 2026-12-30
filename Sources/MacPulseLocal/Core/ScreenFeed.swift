import AppKit

// A task-scoped screen feed. Only changed frames replace the cached image.
@MainActor
final class ScreenFeed {
    struct Frame {
        let image: CGImage
        let bounds: CGRect
        let capturedAt: Date
    }
    private let integrations: LocalIntegrations
    private var polling: Task<Void, Never>?
    private var generation = UUID()
    private var latest: Frame?
    private var fingerprint: Int?
    private var pid: pid_t = 0
    private var mode = AgentMode.background

    init(integrations: LocalIntegrations) { self.integrations = integrations }

    func start(pid: pid_t, mode: AgentMode) {
        stop()
        self.pid = pid; self.mode = mode
        polling = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                _ = try? await self.refresh()
                try? await Task.sleep(for: .milliseconds(1500))
            }
        }
    }

    func stop() {
        generation = UUID()
        polling?.cancel(); polling = nil
        latest = nil; fingerprint = nil
    }

    func invalidate() {
        generation = UUID()
        latest = nil; fingerprint = nil
    }

    func frame() async throws -> Frame {
        if let latest, Date().timeIntervalSince(latest.capturedAt) < 2 { return latest }
        return try await refresh()
    }

    func stillMatches(_ original: Frame) async throws -> Bool {
        let current = try await refresh()
        guard current.bounds == original.bounds, let a = sample(original.image), let b = sample(current.image) else { return false }
        let difference = zip(a, b).reduce(0.0) { $0 + abs(Double($1.0) - Double($1.1)) } / Double(a.count)
        return difference < 8
    }

    private func sample(_ image: CGImage) -> [UInt8]? {
        guard let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8,
                                      bytesPerRow: 256, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.draw(image, in: CGRect(x: 0, y: 0, width: 64, height: 64))
        guard let data = context.data else { return nil }
        return Array(UnsafeBufferPointer(start: data.assumingMemoryBound(to: UInt8.self), count: 256 * 64))
    }

    private func refresh() async throws -> Frame {
        let id = generation
        let capture = mode == .drive ? try await integrations.captureImage(excludingSelf: true)
            : try await integrations.captureWindow(pid: pid)
        let frame = Frame(image: capture.image, bounds: capture.bounds, capturedAt: Date())
        guard generation == id, !Task.isCancelled else { throw CancellationError() }
        let signature = digest(capture.image, bounds: capture.bounds)
        if fingerprint != signature {
            latest = frame
            fingerprint = signature
        } else if let previous = latest {
            latest = Frame(image: previous.image, bounds: previous.bounds, capturedAt: frame.capturedAt)
        }
        return latest ?? frame
    }

    private func digest(_ image: CGImage, bounds: CGRect) -> Int {
        var hasher = Hasher()
        hasher.combine(bounds.origin.x); hasher.combine(bounds.origin.y)
        hasher.combine(bounds.width); hasher.combine(bounds.height)
        guard let context = CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8,
                                      bytesPerRow: 512, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return 0 }
        context.draw(image, in: CGRect(x: 0, y: 0, width: 128, height: 128))
        if let data = context.data { hasher.combine(bytes: UnsafeRawBufferPointer(start: data, count: 512 * 128)) }
        return hasher.finalize()
    }
}
