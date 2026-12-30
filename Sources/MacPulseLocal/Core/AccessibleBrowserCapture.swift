import AppKit
import ApplicationServices
import ScreenCaptureKit

@MainActor
enum AccessibleBrowserCapture {
    private static func failure(_ detail: String) -> NSError {
        NSError(domain: "BrowserScrollCapture", code: 1, userInfo: [NSLocalizedDescriptionKey: detail])
    }
    private static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success else { return nil }
        return value
    }
    private static func element(_ value: CFTypeRef?) -> AXUIElement? {
        guard let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeBitCast(value, to: AXUIElement.self)
    }
    private static func rect(_ element: AXUIElement) -> CGRect? {
        guard let p = attribute(element, kAXPositionAttribute), let s = attribute(element, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(unsafeBitCast(p, to: AXValue.self), .cgPoint, &point),
              AXValueGetValue(unsafeBitCast(s, to: AXValue.self), .cgSize, &size) else { return nil }
        return CGRect(origin: point, size: size)
    }
    private static func value(_ bar: AXUIElement) -> Double? {
        (attribute(bar, kAXValueAttribute) as? NSNumber)?.doubleValue
    }
    private static func set(_ bar: AXUIElement, _ value: Double) -> Bool {
        AXUIElementSetAttributeValue(bar, kAXValueAttribute as CFString, NSNumber(value: value)) == .success
    }
    private static func sample(_ image: CGImage, rows: Int) -> [UInt8]? {
        var pixels = [UInt8](repeating: 0, count: 48 * rows)
        let ok = pixels.withUnsafeMutableBytes { raw -> Bool in
            guard let ctx = CGContext(data: raw.baseAddress, width: 48, height: rows, bitsPerComponent: 8,
                                      bytesPerRow: 48, space: CGColorSpaceCreateDeviceGray(),
                                      bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.interpolationQuality = .low
            ctx.draw(image, in: CGRect(x: 0, y: 0, width: 48, height: rows))
            return true
        }
        return ok ? pixels : nil
    }
    private static func displacement(_ previous: CGImage, _ current: CGImage) -> Int? {
        let rows = min(400, previous.height / 3)
        guard rows >= 40, let a = sample(previous, rows: rows), let b = sample(current, rows: rows) else { return nil }
        var best = Double.infinity, shift = 0
        // CGContext's sampled rows run in the opposite direction to image crop coordinates.
        for delta in 1..<(rows - max(12, rows / 10)) {
            var difference = 0.0, n = 0
            for y in stride(from: 2, to: rows - delta - 2, by: 2) {
                for x in stride(from: 1, to: 47, by: 3) {
                    difference += Double(abs(Int(a[(y + delta) * 48 + x]) - Int(b[y * 48 + x])))
                    n += 1
                }
            }
            let score = difference / Double(max(1, n)) + abs(Double(delta) / Double(rows) - 0.65) * 0.5
            if score < best { best = score; shift = delta }
        }
        guard shift > 0, best < 28 else { return nil }
        return Int((Double(shift) / Double(rows) * Double(previous.height)).rounded())
    }

    private static func similar(_ a: CGImage, _ b: CGImage) -> Bool {
        guard let x = sample(a, rows: 100), let y = sample(b, rows: 100) else { return false }
        let difference = zip(x, y).reduce(0.0) { $0 + Double(abs(Int($1.0) - Int($1.1))) }
        return difference / Double(x.count) < 1.5
    }

    // Activate only the source the user selected for preview. Background windows
    // can produce blank ScreenCaptureKit thumbnails until their Space is visible.
    static func preview(_ target: LocalIntegrations.CaptureTarget) async throws -> CGImage {
        guard AXIsProcessTrusted() else { throw failure("Accessibility permission required.") }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        guard let source = content.windows.first(where: { $0.windowID == target.number }),
              let pid = source.owningApplication?.processID,
              let app = NSRunningApplication(processIdentifier: pid) else { throw failure("Window nahi mili.") }
        let appElement = AXUIElementCreateApplication(pid)
        let windows = attribute(appElement, kAXWindowsAttribute) as? [AXUIElement] ?? []
        let title = source.title ?? ""
        let window = windows.first { candidate in
            guard let bounds = rect(candidate) else { return false }
            return abs(bounds.midX - source.frame.midX) < 8 && abs(bounds.midY - source.frame.midY) < 8 &&
                abs(bounds.width - source.frame.width) < 8 && abs(bounds.height - source.frame.height) < 8
                && (title.isEmpty || (attribute(candidate, kAXTitleAttribute) as? String) == title)
        } ?? windows.first { !title.isEmpty && (attribute($0, kAXTitleAttribute) as? String) == title }
        guard let window else { throw failure("Window Accessibility mein nahi mili.") }
        let minimized = (attribute(window, kAXMinimizedAttribute) as? NSNumber)?.boolValue == true
        defer {
            if minimized { _ = AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanTrue) }
            NSApp.activate(ignoringOtherApps: true)
        }
        app.activate(options: [])
        _ = AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        _ = AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        _ = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        try await Task.sleep(for: .milliseconds(500))
        guard !Task.isCancelled, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              let bounds = rect(window) else { throw CocoaError(.userCancelled) }
        let onscreen = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let front = onscreen.first { ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid &&
            ($0[kCGWindowLayer as String] as? NSNumber)?.intValue == 0 }
        guard (front?[kCGWindowNumber as String] as? NSNumber)?.uint32Value == target.number else {
            throw failure("Window ko us Space par open karein.")
        }
        let visible = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let display = visible.displays.first(where: { $0.frame.contains(CGPoint(x: bounds.midX, y: bounds.midY)) }) else {
            throw failure("Display nahi mili.")
        }
        let crop = bounds.intersection(display.frame)
        let config = SCStreamConfiguration()
        let scale = min(1.0, 680.0 / Double(max(1, display.width)))
        config.width = max(1, Int(Double(display.width) * scale))
        config.height = max(1, Int(Double(display.height) * scale))
        config.showsCursor = false
        let image = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<CGImage, Error>) in
            SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: display, excludingWindows: []),
                                             configuration: config) { image, error in
                if let error { continuation.resume(throwing: error) }
                else if let image { continuation.resume(returning: image) }
                else { continuation.resume(throwing: CocoaError(.fileReadUnknown)) }
            }
        }
        let sx = CGFloat(image.width) / display.frame.width, sy = CGFloat(image.height) / display.frame.height
        let local = CGRect(x: (crop.minX - display.frame.minX) * sx, y: (crop.minY - display.frame.minY) * sy,
                           width: crop.width * sx, height: crop.height * sy).integral
        guard let result = image.cropping(to: local) else { throw CocoaError(.fileReadUnknown) }
        return result
    }

    static func capture(_ target: LocalIntegrations.CaptureTarget, using integrations: LocalIntegrations,
                        pid: pid_t, title: String, frame: CGRect) async throws -> CGImage {
        guard AXIsProcessTrusted(), let app = NSRunningApplication(processIdentifier: pid) else {
            throw failure("MacPulse ke liye Accessibility permission enable karein.")
        }
        let previousApp = NSWorkspace.shared.frontmostApplication
        defer {
            if let previousApp, previousApp.processIdentifier != pid { previousApp.activate(options: []) }
        }
        let appElement = AXUIElementCreateApplication(pid)
        app.activate(options: [])
        try await Task.sleep(for: .milliseconds(250))
        guard let windows = attribute(appElement, kAXWindowsAttribute) as? [AXUIElement] else {
            throw failure("Selected browser window Accessibility mein nahi mili.")
        }
        let titleMatches = title.isEmpty ? [] : windows.filter { (attribute($0, kAXTitleAttribute) as? String) == title }
        let candidates = titleMatches.isEmpty ? windows : titleMatches
        let window = candidates.first {
            guard let bounds = rect($0) else { return false }
            return abs(bounds.midX - frame.midX) < 8 && abs(bounds.midY - frame.midY) < 8 &&
                abs(bounds.width - frame.width) < 8 && abs(bounds.height - frame.height) < 8
        } ?? titleMatches.first
        guard let window else { throw CocoaError(.fileReadNoSuchFile) }
        _ = AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
        _ = AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
        _ = AXUIElementPerformAction(window, kAXRaiseAction as CFString)
        try await Task.sleep(for: .milliseconds(300))
        guard let windowRect = rect(window) else { throw CocoaError(.fileReadNoSuchFile) }
        try await Task.sleep(for: .milliseconds(400))
        let onscreen = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let frontWindow = onscreen.first {
            ($0[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid &&
                ($0[kCGWindowLayer as String] as? NSNumber)?.intValue == 0
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid,
              (frontWindow?[kCGWindowNumber as String] as? NSNumber)?.uint32Value == target.number else {
            throw failure("Browser window foreground mein nahi aa saki. Us Space par switch karein.")
        }
        var queue = [window], index = 0
        var scrollArea: (CGRect, AXUIElement?)?
        while index < queue.count && index < 5000 {
            let node = queue[index]; index += 1
            let role = attribute(node, kAXRoleAttribute) as? String
            if role == kAXScrollAreaRole || role == "AXWebArea",
               let bounds = rect(node), bounds.width > 100, bounds.height > 100 {
                let visible = bounds.intersection(windowRect)
                if !visible.isNull, visible.width > 100, visible.height > 100,
                   scrollArea == nil || visible.width * visible.height > scrollArea!.0.width * scrollArea!.0.height {
                    scrollArea = (visible, element(attribute(node, "AXVerticalScrollBar")))
                }
            }
            if role != "AXWebArea", let children = attribute(node, kAXChildrenAttribute) as? [AXUIElement], queue.count < 6000 {
                queue.append(contentsOf: children)
            }
        }
        guard let (area, bar) = scrollArea else { throw failure("Browser ka page area detect nahi hua.") }
        let original = bar.flatMap { value($0) }
        let viewport = area.intersection(windowRect)
        guard viewport.width > 100, viewport.height > 100 else { throw CocoaError(.fileReadUnknown) }
        func wheel(_ down: Bool) {
            let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1,
                                wheel1: Int32(viewport.height * 0.65) * (down ? -1 : 1), wheel2: 0, wheel3: 0)
            event?.location = CGPoint(x: viewport.midX, y: viewport.midY)
            event?.post(tap: .cghidEventTap)
        }
        var restoreSteps = 0
        let hasBar = bar.map { set($0, 0) } ?? false
        defer {
            if hasBar, let bar, let original { _ = set(bar, original) }
            else { for _ in 0..<restoreSteps { wheel(true) } }
        }
        func shot() async throws -> CGImage {
            try await Task.sleep(for: .milliseconds(350))
            guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { throw CocoaError(.userCancelled) }
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first(where: { $0.frame.contains(CGPoint(x: viewport.midX, y: viewport.midY)) }),
                  display.frame.contains(viewport) else { throw failure("Browser window ko ek display par poora laayein.") }
            let config = SCStreamConfiguration()
            config.width = display.width
            config.height = display.height
            config.showsCursor = false
            let image = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<CGImage, Error>) in
                SCScreenshotManager.captureImage(contentFilter: SCContentFilter(display: display, excludingWindows: []),
                                                 configuration: config) { image, error in
                    if let error { continuation.resume(throwing: error) }
                    else if let image { continuation.resume(returning: image) }
                    else { continuation.resume(throwing: CocoaError(.fileReadUnknown)) }
                }
            }
            let sx = CGFloat(image.width) / display.frame.width, sy = CGFloat(image.height) / display.frame.height
            let crop = CGRect(x: (viewport.minX - display.frame.minX) * sx, y: (viewport.minY - display.frame.minY) * sy,
                              width: viewport.width * sx, height: viewport.height * sy).integral
            guard let result = image.cropping(to: crop) else { throw CocoaError(.fileReadUnknown) }
            return result
        }
        var last = try await shot()
        if !hasBar {
            var reachedTop = false
            for _ in 0..<80 {
                wheel(false)
                let next = try await shot()
                if similar(last, next) { last = next; reachedTop = true; break }
                restoreSteps += 1
                last = next
            }
        guard reachedTop else { throw failure("Page ka top detect nahi hua.") }
        }
        var strips = [last], height = last.height
        var position = hasBar ? (bar.flatMap { value($0) } ?? 0) : 0
        var finished = hasBar && position >= 0.999
        for _ in 0..<79 {
            if finished { break }
            wheel(true)
            let next = try await shot()
            if similar(last, next) {
                if !hasBar || position >= 0.99 { finished = true; break }
                throw failure("Browser scroll input accept nahi kar raha.")
            }
            guard let delta = displacement(last, next), delta > 0, delta < next.height else {
                throw failure("Scrolled frames align nahi ho sake.")
            }
            if hasBar {
                guard let newPosition = bar.flatMap({ value($0) }), newPosition > position + 0.00001 else {
                    throw CocoaError(.fileReadUnknown)
                }
                position = newPosition
                finished = position >= 0.999
            }
            guard let strip = next.cropping(to: CGRect(x: 0, y: next.height - delta, width: next.width, height: delta)),
                  height + delta <= 30000, Double(next.width) * Double(height + delta) <= 100_000_000 else {
                throw CocoaError(.fileReadTooLarge)
            }
            strips.append(strip); height += delta; last = next
        }
        guard finished, let ctx = CGContext(data: nil, width: last.width, height: height, bitsPerComponent: 8,
                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw CocoaError(.fileReadUnknown) }
        var y = height
        for strip in strips {
            y -= strip.height
            ctx.draw(strip, in: CGRect(x: 0, y: y, width: strip.width, height: strip.height))
        }
        guard let image = ctx.makeImage() else { throw CocoaError(.fileReadUnknown) }
        return image
    }
}
