import AppKit
import ApplicationServices
import ScreenCaptureKit

private struct BrowserMetrics: Decodable {
    let width: Double
    let height: Double
    let outerWidth: Double
    let outerHeight: Double
    let y: Double
    let total: Double
    let title: String
}

extension LocalIntegrations {
    // Browser automation must be enabled in the browser's developer settings.
    @MainActor
    func captureWorkspaceTarget(_ target: CaptureTarget) async throws -> CGImage {
        guard target.browser != nil else { return try await captureTarget(target) }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        let window = content.windows.first { $0.windowID == target.number }
        var failures: [String] = []
        do { return try await captureScriptedBrowser(target) }
        catch { failures.append(error.localizedDescription) }
        if let window, let pid = window.owningApplication?.processID {
            do {
                return try await AccessibleBrowserCapture.capture(target, using: self, pid: pid,
                                                                 title: window.title ?? "", frame: window.frame)
            } catch { failures.append(error.localizedDescription) }
        }
        throw NSError(domain: "BrowserCapture", code: 5, userInfo: [NSLocalizedDescriptionKey:
            "Full page capture complete nahi hua. " + failures.joined(separator: " · ")])
    }

    @MainActor
    private func captureScriptedBrowser(_ target: CaptureTarget) async throws -> CGImage {
        guard target.kind == .window else { return try await captureTarget(target) }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let window = content.windows.first(where: { $0.windowID == target.number }),
              let bundle = window.owningApplication?.bundleIdentifier else { return try await captureTarget(target) }
        let safari = bundle == "com.apple.Safari" || bundle == "com.apple.SafariTechnologyPreview"
        let chrome = ["com.google.Chrome", "com.google.Chrome.canary", "com.microsoft.edgemac", "com.brave.Browser", "com.vivaldi.Vivaldi"].contains(bundle)
        if bundle.lowercased().contains("firefox") || bundle.lowercased().contains("waterfox") {
            throw NSError(domain: "BrowserCapture", code: 4, userInfo: [NSLocalizedDescriptionKey:
                "Is browser ke liye full page capture available nahi hai. Safari ya Chrome mein page kholkar capture karein."])
        }
        guard safari || chrome else { return try await captureTarget(target) }
        func run(_ js: String) throws -> String {
            let escaped = js.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            let command = safari ? "do JavaScript \"\(escaped)\" in current tab of front window" :
                "execute active tab of front window javascript \"\(escaped)\""
            let script = NSAppleScript(source: "tell application id \"\(bundle)\"\n\(command)\nend tell")
            var error: NSDictionary?
            let value = script?.executeAndReturnError(&error).stringValue
            guard error == nil, let value else {
                let detail = (error?[NSAppleScript.errorMessage] as? String).map { " " + $0 } ?? ""
                throw NSError(domain: "BrowserCapture", code: 1, userInfo: [NSLocalizedDescriptionKey:
                    "Full page ke liye browser mein Allow JavaScript from Apple Events aur macOS Automation permission enable karein." + detail])
            }
            return value
        }
        func metrics() throws -> BrowserMetrics {
            let json = try run("JSON.stringify({width:innerWidth,height:innerHeight,outerWidth:outerWidth,outerHeight:outerHeight,y:scrollY,total:Math.max(document.documentElement.scrollHeight,document.body?.scrollHeight||0),title:document.title})")
            return try JSONDecoder().decode(BrowserMetrics.self, from: Data(json.utf8))
        }
        let initial = try metrics()
        guard !initial.title.isEmpty, target.title.localizedCaseInsensitiveContains(initial.title),
              initial.width > 0, initial.height > 0, initial.outerWidth > 0,
              initial.outerHeight >= initial.height else {
            throw NSError(domain: "BrowserCapture", code: 2, userInfo: [NSLocalizedDescriptionKey:
                "Selected browser window ka active tab front mein laayein, phir source select karein."])
        }
        func scroll(_ y: Double) throws {
            _ = try run("window.scrollTo({top:\(max(0, y)),behavior:'instant'});String(scrollY)")
        }
        var strips: [CGImage] = []
        var covered = 0.0
        var outputWidth = 0
        var outputHeight = 0
        do {
            for _ in 0..<80 {
                try scroll(covered)
                try await Task.sleep(for: .milliseconds(220))
                let m = try metrics()
                guard m.title == initial.title, abs(m.width - initial.width) < 2,
                      abs(m.height - initial.height) < 2 else { throw CocoaError(.userCancelled) }
                let shot = try await captureTarget(target)
                let scale = Double(shot.width) / m.outerWidth
                let top = max(0, Double(shot.height) - m.height * scale)
                let left = max(0, (Double(shot.width) - m.width * scale) / 2)
                let start = max(0, covered - m.y)
                let end = min(m.height, m.total - m.y)
                guard end > start else { break }
                let rect = CGRect(x: floor(left), y: floor(top + start * scale),
                                  width: floor(m.width * scale), height: floor((end - start) * scale)).integral
                    .intersection(CGRect(x: 0, y: 0, width: shot.width, height: shot.height))
                guard let strip = shot.cropping(to: rect), strip.height > 0,
                      outputHeight + strip.height <= 30000,
                      Double(strip.width) * Double(outputHeight + strip.height) <= 100_000_000 else {
                    throw NSError(domain: "BrowserCapture", code: 3, userInfo: [NSLocalizedDescriptionKey: "Page image size limit se badi hai."])
                }
                outputWidth = strip.width
                strips.append(strip); outputHeight += strip.height
                let next = m.y + end
                guard next > covered else { throw CocoaError(.fileReadUnknown) }
                covered = next
                if covered >= m.total - 1 { break }
            }
            _ = try? scroll(initial.y)
            guard covered >= initial.total - 1, outputWidth > 0, outputHeight > 0,
                  let context = CGContext(data: nil, width: outputWidth, height: outputHeight, bitsPerComponent: 8,
                                          bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
                throw CocoaError(.fileReadUnknown)
            }
            var y = outputHeight
            for strip in strips {
                y -= strip.height
                context.draw(strip, in: CGRect(x: 0, y: y, width: strip.width, height: strip.height))
            }
            guard let image = context.makeImage() else { throw CocoaError(.fileReadUnknown) }
            return image
        } catch {
            _ = try? scroll(initial.y)
            throw error
        }
    }
}

extension LocalIntegrations {
    // Capture the foreground browser page directly; the global shortcut must
    // not activate the chat window before identifying the source.
    @MainActor
    func captureCurrentScreenWithScroll() async throws -> CGImage {
        guard await Permissions().screenAccessAvailable() else {
            CGRequestScreenCaptureAccess()
            throw NSError(domain: "MacPulse", code: 1, userInfo: [NSLocalizedDescriptionKey: "Screen Recording permission enable karein."])
        }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let order = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let frontID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let candidates = order.compactMap { info -> SCWindow? in
            guard (info[kCGWindowLayer as String] as? NSNumber)?.intValue == 0,
                  let number = (info[kCGWindowNumber as String] as? NSNumber)?.uint32Value,
                  let window = content.windows.first(where: { $0.windowID == number }),
                  window.owningApplication?.processID != ownPID,
                  window.frame.width > 100, window.frame.height > 100 else { return nil }
            return window
        }
        let window = candidates.first(where: { $0.owningApplication?.processID == frontID }) ?? candidates.first
        let browserIDs: Set<String> = ["com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.google.Chrome",
            "com.google.Chrome.canary", "com.microsoft.edgemac", "com.brave.Browser", "com.vivaldi.Vivaldi", "org.mozilla.firefox"]
        let image: CGImage
        if let window, let app = window.owningApplication,
           browserIDs.contains(app.bundleIdentifier) {
            let bundle = app.bundleIdentifier
            let target = CaptureTarget(kind: .window, number: window.windowID, title: window.title ?? app.applicationName,
                                       browser: app.applicationName, browserBundle: bundle)
            image = try await captureWorkspaceTarget(target)
        } else if let window, let app = window.owningApplication, AXIsProcessTrusted(),
                  let scrolling = try? await AccessibleBrowserCapture.capture(
                    CaptureTarget(kind: .window, number: window.windowID, title: window.title ?? app.applicationName),
                    using: self, pid: app.processID, title: window.title ?? "", frame: window.frame) {
            image = scrolling
        } else {
            // Some apps expose no scroll area. Capture the visible display and
            // explicitly identify it as a visible-screen capture.
            try Task.checkCancellation()
            image = try await captureImage(excludingSelf: true).image
        }
        return image
    }
}
