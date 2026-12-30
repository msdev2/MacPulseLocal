import AppKit
import ApplicationServices

@MainActor
enum BrowserPageReader {
    private static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value
    }

    static func application(for url: URL?) -> NSRunningApplication? {
        guard let url, let bundle = Bundle(url: url)?.bundleIdentifier else { return nil }
        return NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first
    }

    static func selectedText() -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let root = AXUIElementCreateSystemWide()
        guard let focused = attribute(root, kAXFocusedUIElementAttribute),
              CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
        return attribute(focused as! AXUIElement, kAXSelectedTextAttribute) as? String
    }

    private static func urlAttribute(_ element: AXUIElement) -> URL? {
        if let url = attribute(element, kAXURLAttribute) as? URL { return url }
        if let value = attribute(element, kAXURLAttribute) as? String { return URL(string: value) }
        return nil
    }

    // YouTube search results also expose video IDs in the public results page.
    // Use this when Safari does not expose link URLs through Accessibility.
    static func youtubeSearchVideoURL(from page: URL) async -> URL? {
        let host = (page.host ?? "").lowercased()
        guard (host == "youtube.com" || host == "www.youtube.com"), page.path == "/results" else { return nil }
        var request = URLRequest(url: page)
        request.timeoutInterval = 12
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 Version/18.0 Safari/605.1.15", forHTTPHeaderField: "User-Agent")
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200, data.count < 12_000_000,
              let html = String(data: data, encoding: .utf8),
              let regex = try? NSRegularExpression(pattern: #""videoRenderer"\s*:\s*\{\s*"videoId"\s*:\s*"([A-Za-z0-9_-]{11})""#),
              let match = regex.firstMatch(in: html, range: NSRange(html.startIndex..., in: html)),
              let range = Range(match.range(at: 1), in: html) else { return nil }
        var result = URLComponents(string: "https://www.youtube.com/watch")
        result?.queryItems = [URLQueryItem(name: "v", value: String(html[range]))]
        return result?.url
    }

    // Read actual video links from the requested page, never synthesize a URL.
    static func videoURL(in app: NSRunningApplication, matching expected: URL?) -> URL? {
        guard AXIsProcessTrusted(), !app.isTerminated else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.5)
        guard let window = attribute(root, kAXFocusedWindowAttribute),
              CFGetTypeID(window) == AXUIElementGetTypeID() else { return nil }
        var queue: [(AXUIElement, Int, Bool)] = [(window as! AXUIElement, 0, false)]
        var index = 0
        var matched = expected == nil
        var videos: [URL] = []
        while index < queue.count && index < 1600 {
            let (element, depth, inPage) = queue[index]
            index += 1
            let role = attribute(element, kAXRoleAttribute) as? String ?? ""
            let web = inPage || role == "AXWebArea"
            if role == "AXWebArea", let expected, let actual = urlAttribute(element) {
                let wanted = URLComponents(url: expected, resolvingAgainstBaseURL: false)?.queryItems ?? []
                let observed = URLComponents(url: actual, resolvingAgainstBaseURL: false)?.queryItems ?? []
                func host(_ url: URL) -> String { (url.host ?? "").lowercased().replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression) }
                if host(actual) == host(expected) && wanted.allSatisfy({ item in
                    observed.contains(where: { $0.name == item.name && $0.value == item.value })
                }) { matched = true }
            }
            if web, role == "AXLink", let url = urlAttribute(element) {
                let host = (url.host ?? "").lowercased()
                let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
                if (host == "youtube.com" || host.hasSuffix(".youtube.com")),
                   url.path == "/watch", parts?.queryItems?.contains(where: { $0.name == "v" && !($0.value ?? "").isEmpty }) == true {
                    videos.append(url)
                    if matched { return url }
                }
            }
            if depth < 18, let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] {
                queue.append(contentsOf: children.prefix(150).map { ($0, depth + 1, web) })
            }
        }
        return matched ? videos.first : nil
    }

    // Read only web content from the chosen browser's focused window.
    static func text(in app: NSRunningApplication, matching expected: URL? = nil) -> String? {
        guard AXIsProcessTrusted(), !app.isTerminated else { return nil }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.5)
        guard let window = attribute(root, kAXFocusedWindowAttribute),
              CFGetTypeID(window) == AXUIElementGetTypeID() else { return nil }
        var queue: [(AXUIElement, Int, Bool)] = [(window as! AXUIElement, 0, false)]
        var index = 0
        var parts: [String] = []
        var length = 0
        var matchedPage = expected == nil
        while index < queue.count && index < 1200 && length < 18000 {
            let (element, depth, inWebPage) = queue[index]
            index += 1
            let role = attribute(element, kAXRoleAttribute) as? String ?? ""
            let webPage = inWebPage || role == "AXWebArea"
            if role == "AXWebArea", let expected,
               let actual = urlAttribute(element) {
                func host(_ url: URL) -> String { (url.host ?? "").lowercased().replacingOccurrences(of: "^www\\.", with: "", options: .regularExpression) }
                let wanted = URLComponents(url: expected, resolvingAgainstBaseURL: false)?.queryItems ?? []
                let observed = URLComponents(url: actual, resolvingAgainstBaseURL: false)?.queryItems ?? []
                if host(actual) == host(expected) && wanted.allSatisfy({ item in
                    observed.contains(where: { $0.name == item.name && $0.value == item.value })
                }) { matchedPage = true }
            }
            if webPage && ["AXStaticText", "AXLink", "AXHeading"].contains(role),
               let value = (attribute(element, kAXValueAttribute) as? String)
                    ?? (attribute(element, kAXTitleAttribute) as? String) {
                let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !clean.isEmpty && parts.last != clean {
                    parts.append(String(clean.prefix(1500)))
                    length += clean.count
                }
            }
            if depth < 18, let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] {
                queue.append(contentsOf: children.prefix(150).map { ($0, depth + 1, webPage) })
            }
        }
        return !matchedPage || parts.isEmpty ? nil : parts.joined(separator: "\n")
    }
}
