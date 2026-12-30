import AppKit
import ScreenCaptureKit

struct BrowserTab: Identifiable {
    let bundle: String
    let windowID: String
    let index: Int
    let title: String
    let url: String
    let frame: CGRect
    let activeIndex: Int
    var id: String { bundle + ":" + windowID + ":" + String(index) }
}

extension LocalIntegrations {
    private func installedBrowsers() -> [URL] {
        let ids = ["com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.google.Chrome",
                   "com.google.Chrome.canary", "com.microsoft.edgemac", "com.brave.Browser", "com.vivaldi.Vivaldi"]
        return ids.compactMap { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
    }

    // Compare names from the installed browsers with the spoken text. Transliteration
    // handles phonetic Hindi without maintaining a list of spoken app names.
    private func browserWords(_ value: String) -> [String] {
        let latin = value.applyingTransform(.toLatin, reverse: false) ?? value
        return latin.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased().replacingOccurrences(of: "ph", with: "f")
            .split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    @MainActor
    func mentionedBrowser(in text: String) -> URL? {
        let words = browserWords(text)
        guard !words.isEmpty else { return nil }
        struct Match { let url: URL; let range: Range<Int> }
        var matches: [Match] = []
        for url in installedBrowsers() {
            let name = browserWords(url.deletingPathExtension().lastPathComponent)
            guard let last = name.last else { continue }
            let variants = name.count > 1 && last.count >= 4 ? [name, [last]] : [name]
            for variant in variants where !variant.isEmpty && variant.count <= words.count {
                for start in 0...(words.count - variant.count) where Array(words[start..<(start + variant.count)]) == variant {
                    matches.append(Match(url: url, range: start..<(start + variant.count)))
                }
            }
        }
        // Prefer a full name over a shorter name contained inside it.
        let maximal = matches.filter { candidate in
            !matches.contains { other in
                other.range.count > candidate.range.count &&
                other.range.lowerBound <= candidate.range.lowerBound && other.range.upperBound >= candidate.range.upperBound
            }
        }
        let urls = Set(maximal.map(\.url))
        return urls.count == 1 ? urls.first : nil
    }

    @MainActor
    func browserURL(matching name: String) -> URL? {
        let requested = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !requested.isEmpty else { return nil }
        let urls = installedBrowsers()
        if let exact = urls.first(where: { $0.deletingPathExtension().lastPathComponent.lowercased() == requested }) {
            return exact
        }
        return mentionedBrowser(in: requested)
    }

    @MainActor
    func launchBrowser(named name: String?, context: String? = nil) async -> (message: String, success: Bool, url: URL?) {
        let workspace = NSWorkspace.shared
        let requested = (name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let url: URL?
        if let grounded = context.flatMap({ mentionedBrowser(in: $0) }) {
            url = grounded
        } else if requested.isEmpty {
            url = workspace.urlForApplication(toOpen: URL(string: "https://example.com")!)
        } else {
            url = browserURL(matching: requested)
        }
        guard let url else { return ("Browser clear nahi mila. Kaunsa browser open karna hai?", false, nil) }
        do {
            _ = try await workspace.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            return ("\(url.deletingPathExtension().lastPathComponent) open हो गया है।", true, url)
        } catch { return ("Browser open nahi ho saka: \(error.localizedDescription)", false, nil) }
    }

    @MainActor
    func openBrowserTab(browser: String?) async throws -> String {
        let supported = ["com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.google.Chrome",
                         "com.google.Chrome.canary", "com.microsoft.edgemac", "com.brave.Browser", "com.vivaldi.Vivaldi"]
        let workspace = NSWorkspace.shared
        let installed = supported.compactMap { id -> (String, URL)? in
            guard let url = workspace.urlForApplication(withBundleIdentifier: id) else { return nil }
            return (id, url)
        }
        let requested = (browser ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let target: (String, URL)?
        if !requested.isEmpty {
            var name = requested.lowercased()
            for suffix in [" browser", " ब्राउज़र"] where name.hasSuffix(suffix) {
                name = String(name.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            target = installed.first { $0.1.deletingPathExtension().lastPathComponent.lowercased() == name }
                ?? installed.first { $0.1.deletingPathExtension().lastPathComponent.lowercased().hasSuffix(" " + name) }
        } else {
            let front = workspace.frontmostApplication?.bundleIdentifier
            let defaultURL = workspace.urlForApplication(toOpen: URL(string: "https://example.com")!)
            target = installed.first { $0.0 == front } ?? installed.first { $0.1 == defaultURL }
        }
        guard let (bundle, url) = target else {
            return "Browser clear nahi mila. Kaunse supported browser mein new tab kholna hai?"
        }
        let body: String
        if bundle.hasPrefix("com.apple.Safari") {
            body = """
            if (count of windows) is 0 then
                make new document
            else
                tell front window
                    set current tab to (make new tab with properties {URL:"about:blank"})
                end tell
            end if
            activate
            """
        } else {
            body = """
            if (count of windows) is 0 then
                make new window
            else
                tell front window to make new tab at end of tabs with properties {URL:"about:blank"}
            end if
            activate
            """
        }
        _ = try browserScript(bundle, body)
        return "\(url.deletingPathExtension().lastPathComponent) में new tab खुल गया है।"
    }

    @MainActor
    private func browserScript(_ bundle: String, _ body: String) throws -> NSAppleEventDescriptor {
        guard ["com.apple.Safari", "com.apple.SafariTechnologyPreview", "com.google.Chrome",
               "com.google.Chrome.canary", "com.microsoft.edgemac", "com.brave.Browser", "com.vivaldi.Vivaldi"].contains(bundle) else {
            throw NSError(domain: "BrowserTabs", code: 1, userInfo: [NSLocalizedDescriptionKey:
                "Is browser ka tab selector supported nahi hai. Safari ya Chromium browser use karein."])
        }
        let script = NSAppleScript(source: "tell application id \"\(bundle)\"\n\(body)\nend tell")
        var error: NSDictionary?
        let result = script?.executeAndReturnError(&error)
        guard error == nil, let result else {
            let detail = error?[NSAppleScript.errorMessage] as? String ?? "Automation access check karein."
            throw NSError(domain: "BrowserTabs", code: 2, userInfo: [NSLocalizedDescriptionKey:
                "Browser tabs access nahi mila. System Settings > Privacy & Security > Automation check karein. " + detail])
        }
        return result
    }

    @MainActor
    func browserTabs(for target: CaptureTarget) async throws -> [BrowserTab] {
        guard let bundle = target.browserBundle else { throw CocoaError(.fileReadNoSuchFile) }
        let safari = bundle.hasPrefix("com.apple.Safari")
        let titleProperty = safari ? "name" : "title"
        let active = safari ? "index of current tab of w" : "active tab index of w"
        let result = try browserScript(bundle, """
        set rows to {}
        repeat with w in windows
            try
                set tabsList to {}
                set activeNumber to 1
                try
                    set activeNumber to \(active)
                end try
                set windowID to (id of w) as text
                set windowBounds to {0, 0, 0, 0}
                try
                    set windowBounds to bounds of w
                end try
                repeat with n from 1 to (count of tabs of w)
                    set tabTitle to ""
                    set tabURL to ""
                    try
                        set tabTitle to (\(titleProperty) of tab n of w) as text
                    end try
                    try
                        set tabURL to (URL of tab n of w) as text
                    end try
                    set end of tabsList to {n, tabTitle, tabURL}
                end repeat
                set end of rows to {windowID, windowBounds, activeNumber, tabsList}
            end try
        end repeat
        return rows
        """)
        var tabs: [BrowserTab] = []
        for i in 1...max(1, result.numberOfItems) {
            guard let row = result.atIndex(i), let id = row.atIndex(1)?.stringValue,
                  let bounds = row.atIndex(2), let active = row.atIndex(3),
                  let list = row.atIndex(4) else { continue }
            let left = CGFloat(bounds.atIndex(1)?.int32Value ?? 0)
            let top = CGFloat(bounds.atIndex(2)?.int32Value ?? 0)
            let right = CGFloat(bounds.atIndex(3)?.int32Value ?? 0)
            let bottom = CGFloat(bounds.atIndex(4)?.int32Value ?? 0)
            let frame = CGRect(x: left, y: top, width: right - left, height: bottom - top)
            guard list.numberOfItems > 0 else { continue }
            for j in 1...list.numberOfItems {
                guard let item = list.atIndex(j), let number = item.atIndex(1),
                      let title = item.atIndex(2)?.stringValue, let url = item.atIndex(3)?.stringValue else { continue }
                tabs.append(BrowserTab(bundle: bundle, windowID: id, index: Int(number.int32Value),
                                       title: title.isEmpty ? "Untitled tab" : title, url: url, frame: frame,
                                       activeIndex: Int(active.int32Value)))
            }
        }
        guard !tabs.isEmpty else {
            throw NSError(domain: "BrowserTabs", code: 3, userInfo: [NSLocalizedDescriptionKey:
                "Browser ne koi tab return nahi kiya. Browser ki Automation permission aur open windows check karein."])
        }
        return tabs
    }

    @MainActor
    private func setBrowserTab(_ tab: BrowserTab, index: Int, activate: Bool) throws {
        let selection = tab.bundle.hasPrefix("com.apple.Safari")
            ? "set current tab of w to tab \(index) of w"
            : "set active tab index of w to \(index)"
        let focus = activate ? "set index of w to 1\nactivate" : ""
        _ = try browserScript(tab.bundle, """
        repeat with candidate in windows
            if ((id of candidate) as text) is "\(tab.windowID)" then
                set w to contents of candidate
                \(selection)
                \(focus)
                return true
            end if
        end repeat
        error "Selected browser window was closed."
        """)
    }

    @MainActor
    private func windowForTab(_ tab: BrowserTab, onScreen: Bool) async throws -> SCWindow {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: onScreen)
        let candidates = content.windows.filter { $0.owningApplication?.bundleIdentifier == tab.bundle && $0.windowLayer == 0 }
        let titled = candidates.filter { ($0.title ?? "").localizedCaseInsensitiveContains(tab.title) }
        func distance(_ frame: CGRect) -> CGFloat {
            abs(frame.midX - tab.frame.midX) + abs(frame.midY - tab.frame.midY) +
            abs(frame.width - tab.frame.width) + abs(frame.height - tab.frame.height)
        }
        guard let window = (titled.isEmpty ? candidates : titled).min(by: { distance($0.frame) < distance($1.frame) }) else {
            throw CocoaError(.fileReadNoSuchFile)
        }
        return window
    }

    @MainActor
    func captureBrowserTab(_ tab: BrowserTab) async throws -> CGImage {
        try setBrowserTab(tab, index: tab.index, activate: true)
        defer { try? setBrowserTab(tab, index: tab.activeIndex, activate: false) }
        try await Task.sleep(for: .milliseconds(500))
        let window = try await windowForTab(tab, onScreen: true)
        let target = CaptureTarget(kind: .window, number: window.windowID,
                                   title: tab.title, browser: window.owningApplication?.applicationName ?? tab.bundle)
        return try await captureWorkspaceTarget(target)
    }

    @MainActor
    func previewBrowserTab(_ tab: BrowserTab) async throws -> CGImage {
        try setBrowserTab(tab, index: tab.index, activate: true)
        defer {
            try? setBrowserTab(tab, index: tab.activeIndex, activate: false)
        }
        try await Task.sleep(for: .milliseconds(450))
        let window = try await windowForTab(tab, onScreen: true)
        let target = CaptureTarget(kind: .window, number: window.windowID, title: tab.title,
                                   browser: window.owningApplication?.applicationName ?? tab.bundle)
        return try await AccessibleBrowserCapture.preview(target)
    }
}
