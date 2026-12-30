import AppKit
import CoreGraphics
import ScreenCaptureKit

final class LocalIntegrations {
    var onScreenshotCaptured: (@MainActor (NSImage) -> Void)?
    private let studioBaseURL = URL(string: "http://192.168.1.9:8766")!

    struct CaptureTarget: Identifiable, Hashable {
        enum Kind: String { case display, desktop, window }
        let kind: Kind
        let number: UInt32
        let title: String
        var browser: String? = nil
        var browserBundle: String? = nil
        var id: String { kind.rawValue + ":" + String(number) }
    }

    func captureTargets() async throws -> [CaptureTarget] {
        guard await Permissions().screenAccessAvailable() else {
            throw NSError(domain: "MacPulse", code: 1, userInfo: [NSLocalizedDescriptionKey: "Screen Recording permission enable karein."])
        }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
        let screens = NSScreen.screens
        var targets: [CaptureTarget] = []
        for (index, display) in content.displays.enumerated() {
            let name = screens.first { ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)?.uint32Value == display.displayID }?.localizedName ?? "Display \(index + 1)"
            targets.append(.init(kind: .display, number: display.displayID, title: "\(name) · full screen"))
            targets.append(.init(kind: .desktop, number: display.displayID, title: "\(name) · desktop only"))
        }
        let windows = content.windows.filter {
            $0.owningApplication?.processID != ProcessInfo.processInfo.processIdentifier &&
            $0.windowLayer == 0 && $0.frame.width > 80 && $0.frame.height > 60
        }
        let browserIDs: Set<String> = ["com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.google.Chrome", "com.google.Chrome.canary",
                                       "com.microsoft.edgemac", "com.brave.Browser", "com.vivaldi.Vivaldi", "org.mozilla.firefox"]
        var listedBrowsers = Set<String>()
        for window in windows.sorted(by: { $0.isOnScreen && !$1.isOnScreen }) {
            let app = window.owningApplication?.applicationName ?? "Application"
            let title = (window.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let bundle = window.owningApplication?.bundleIdentifier ?? ""
            if browserIDs.contains(bundle) {
                guard listedBrowsers.insert(bundle).inserted else { continue }
                targets.append(.init(kind: .window, number: window.windowID, title: app, browser: app, browserBundle: bundle))
                continue
            }
            guard window.isOnScreen else { continue }
            targets.append(.init(kind: .window, number: window.windowID, title: title.isEmpty ? app : "\(app) — \(title)",
                                 browser: nil))
        }
        return targets
    }

    func captureTarget(_ target: CaptureTarget, thumbnail: Bool = false) async throws -> CGImage {
        guard await Permissions().screenAccessAvailable() else { throw CocoaError(.fileReadNoPermission) }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let filter: SCContentFilter
        let config = SCStreamConfiguration()
        switch target.kind {
        case .window:
            guard let window = content.windows.first(where: { $0.windowID == target.number }) else { throw CocoaError(.fileReadNoSuchFile) }
            filter = SCContentFilter(desktopIndependentWindow: window)
            config.width = max(1, Int(window.frame.width * 2))
            config.height = max(1, Int(window.frame.height * 2))
            config.ignoreShadowsSingleWindow = true
        case .display, .desktop:
            guard let display = content.displays.first(where: { $0.displayID == target.number }) else { throw CocoaError(.fileReadNoSuchFile) }
            if target.kind == .desktop {
                filter = SCContentFilter(display: display, excludingWindows: content.windows)
            } else {
                let own = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
                filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
            }
            config.width = display.width
            config.height = display.height
        }
        if thumbnail {
            let scale = min(1, 340.0 / Double(max(1, config.width)))
            config.width = max(1, Int(Double(config.width) * scale))
            config.height = max(1, Int(Double(config.height) * scale))
        }
        config.showsCursor = false
        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<CGImage, Error>) in
            SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) { image, error in
                if let error { continuation.resume(throwing: error) }
                else if let image { continuation.resume(returning: image) }
                else { continuation.resume(throwing: CocoaError(.fileReadUnknown)) }
            }
        }
    }

    func captureWindow(pid: pid_t) async throws -> (image: CGImage, bounds: CGRect) {
        guard await Permissions().screenAccessAvailable() else {
            CGRequestScreenCaptureAccess()
            throw NSError(domain: "MacPulse", code: 1, userInfo: [NSLocalizedDescriptionKey: "Screen Recording permission enable karke command dobara dein."])
        }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let order = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let ids = order.filter { ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid &&
            ($0[kCGWindowLayer as String] as? NSNumber)?.intValue == 0 }
            .compactMap { ($0[kCGWindowNumber as String] as? NSNumber)?.uint32Value }
        guard let window = ids.compactMap({ id in content.windows.first { $0.windowID == id } })
            .first(where: { $0.frame.width > 80 && $0.frame.height > 60 }) else { throw CocoaError(.fileReadUnknown) }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let config = SCStreamConfiguration()
        config.width = max(1, Int(window.frame.width * 2))
        config.height = max(1, Int(window.frame.height * 2))
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        let image: CGImage = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<CGImage, Error>) in
            SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) { image, error in
                if let error { continuation.resume(throwing: error) }
                else if let image { continuation.resume(returning: image) }
                else { continuation.resume(throwing: CocoaError(.fileReadUnknown)) }
            }
        }
        return (image, window.frame)
    }

    func captureImage(excludingSelf: Bool = false) async throws -> (image: CGImage, bounds: CGRect) {
        guard await Permissions().screenAccessAvailable() else {
            CGRequestScreenCaptureAccess()
            throw NSError(domain: "MacPulse", code: 1, userInfo: [NSLocalizedDescriptionKey: "Screen Recording permission enable karke command dobara dein."])
        }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        let pointer = CGEvent(source: nil)?.location ?? .zero
        guard let display = content.displays.first(where: { $0.frame.contains(pointer) }) ?? content.displays.first else {
            throw CocoaError(.fileReadUnknown)
        }
        let filter: SCContentFilter
        if excludingSelf {
            let own = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
            filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])
        } else { filter = SCContentFilter(display: display, excludingWindows: []) }
        let configuration = SCStreamConfiguration()
        configuration.width = display.width
        configuration.height = display.height
        configuration.showsCursor = true
        let image: CGImage = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<CGImage, Error>) in
            SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration) { image, error in
                if let error { continuation.resume(throwing: error) }
                else if let image { continuation.resume(returning: image) }
                else { continuation.resume(throwing: CocoaError(.fileReadUnknown)) }
            }
        }
        return (image, display.frame)
    }

    func captureScreenshotToClipboard() async throws -> String {
        let image = try await captureImage().image
        let captured = NSImage(cgImage: image, size: .zero)
        await MainActor.run { onScreenshotCaptured?(captured) }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects([captured])
        return "स्क्रीनशॉट क्लिपबोर्ड पर कॉपी हो गया है।"
    }

    func reviewScreen() async throws -> String {
        let image = try await captureImage().image
        guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let session = URLSession.shared
        let (page, _) = try await session.data(from: studioBaseURL)
        guard let html = String(data: page, encoding: .utf8),
              let range = html.range(of: #"const token = "[^"]+""#, options: .regularExpression) else {
            throw OllamaError.invalidResponse
        }
        let token = String(html[range]).components(separatedBy: "\"")[1]
        func post(_ path: String, _ body: [String: String]) async throws -> [String: Any] {
            var request = URLRequest(url: studioBaseURL.appending(path: "api/" + path))
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue(token, forHTTPHeaderField: "X-Toolkit-Token")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, response) = try await session.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw OllamaError.invalidResponse }
            return json
        }
        let job = try await post("run", ["action": "review", "name": "screen.png", "file": png.base64EncodedString()])
        guard let id = job["id"] as? String else { throw OllamaError.invalidResponse }
        for _ in 0..<150 {
            try await Task.sleep(nanoseconds: 1_200_000_000)
            let result = try await post("job", ["id": id])
            if result["state"] as? String == "running" { continue }
            if let message = result["message"] as? String, result["state"] as? String == "error" {
                throw NSError(domain: "MacPulse", code: 2, userInfo: [NSLocalizedDescriptionKey: message])
            }
            guard let output = result["output"] as? String else { throw OllamaError.invalidResponse }
            return output
        }
        throw URLError(.timedOut)
    }

    func regenerateScreen(instruction: String) async throws -> Data {
        let image = try await captureImage().image
        guard let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        return try await regenerateImage(png, instruction: instruction)
    }

    func regenerateImage(_ png: Data, instruction: String) async throws -> Data {
        let session = URLSession.shared
        let (page, _) = try await session.data(from: studioBaseURL)
        guard let html = String(data: page, encoding: .utf8),
              let range = html.range(of: #"const token = "[^"]+""#, options: .regularExpression) else { throw OllamaError.invalidResponse }
        let token = String(html[range]).components(separatedBy: "\"")[1]
        func photos() async throws -> [[String: Any]] {
            let (data, response) = try await session.data(from: studioBaseURL.appending(path: "api/photos"))
            guard (response as? HTTPURLResponse)?.statusCode == 200,
                  let list = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let items = list["items"] as? [[String: Any]] else { throw OllamaError.invalidResponse }
            return items
        }
        func photoID(_ item: [String: Any]) -> String? {
            if let id = item["id"] as? String { return id }
            return (item["id"] as? NSNumber)?.stringValue
        }
        let existing = Set(try await photos().compactMap(photoID))
        let prompt = "Create a UI design concept using the reference screenshot. \(instruction)"
        let boundary = "MacPulse-" + UUID().uuidString
        var body = Data()
        func field(_ name: String, _ value: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        field("action", "generate")
        field("prompt", prompt)
        field("background", "keep")
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"reference\"; filename=\"screen.png\"\r\nContent-Type: image/png\r\n\r\n".utf8))
        body.append(png)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        var request = URLRequest(url: studioBaseURL.appending(path: "photos/create"))
        request.httpMethod = "POST"
        request.timeoutInterval = 150
        request.setValue(token, forHTTPHeaderField: "X-Toolkit-Token")
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        let (created, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw OllamaError.invalidResponse
        }
        let job = (try? JSONSerialization.jsonObject(with: created)) as? [String: Any]
        var id = job.flatMap(photoID)
        for _ in 0..<180 {
            try await Task.sleep(nanoseconds: 2_000_000_000)
            let items = try await photos()
            if id == nil {
                let matches = items.filter { item in
                    guard let candidate = photoID(item), !existing.contains(candidate) else { return false }
                    return item["prompt"] as? String == prompt
                }
                if matches.count == 1 { id = photoID(matches[0]) }
            }
            guard let id, let item = items.first(where: { photoID($0) == id }) else { continue }
            if item["status"] as? String == "error" || item["status"] as? String == "failed" {
                throw NSError(domain: "MacPulse", code: 3, userInfo: [NSLocalizedDescriptionKey: item["error"] as? String ?? "UI generation fail hui."])
            }
            if let path = item["image_url"] as? String, let url = URL(string: path, relativeTo: studioBaseURL)?.absoluteURL,
               url.host == studioBaseURL.host, url.port == studioBaseURL.port {
                return try await session.data(from: url).0
            }
        }
        throw URLError(.timedOut)
    }

    func screenshotReviewerURL() -> URL { studioBaseURL.appending(path: "api/run") }
    func photoStudioURL() -> URL { studioBaseURL }
}
