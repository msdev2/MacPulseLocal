import AppKit

@MainActor
enum InstalledApps {
    private static var cached: [String: URL] = [:]
    private static var refreshed = Date.distantPast

    private static func refresh() {
        guard Date().timeIntervalSince(refreshed) > 60 else { return }
        var apps: [String: URL] = [:]
        let roots = [URL(fileURLWithPath: "/Applications"),
                     URL(fileURLWithPath: "/System/Applications"),
                     FileManager.default.homeDirectoryForCurrentUser.appending(path: "Applications")]
        for root in roots {
            guard let entries = try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { continue }
            for url in entries where url.pathExtension.lowercased() == "app" {
                let name = url.deletingPathExtension().lastPathComponent
                apps[name] = url
            }
        }
        cached = apps
        refreshed = Date()
    }

    static func names() -> [String] {
        refresh()
        return cached.keys.sorted()
    }

    static func hotwordNames(limit: Int = 80) -> [String] {
        refresh()
        let homeApps = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Applications").path
        let sorted = cached.sorted { a, b in
            let aUser = a.value.path.hasPrefix("/Applications/") || a.value.path.hasPrefix(homeApps + "/")
            let bUser = b.value.path.hasPrefix("/Applications/") || b.value.path.hasPrefix(homeApps + "/")
            if aUser != bUser { return aUser }
            return a.key.localizedCaseInsensitiveCompare(b.key) == .orderedAscending
        }
        return Array(sorted.prefix(limit).map(\.key))
    }

    static func candidates(for text: String) -> [String] {
        refresh()
        func words(_ value: String) -> [String] {
            value.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        }
        func phonetic(_ value: String) -> String {
            let latin = value.applyingTransform(.toLatin, reverse: false) ?? value
            return latin.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        }
        let spoken = words(text) + words(phonetic(text))
        let aliases: [String: [String]] = [
            "Google Chrome": ["chrome", "chrom", "क्रोम", "क्रॉम"],
            "Safari": ["सफारी", "सफ़ारी"],
            "Firefox": ["firefox", "फायरफॉक्स"],
            "Terminal": ["टर्मिनल", "terminal"]
        ]
        func distance(_ a: String, _ b: String) -> Int {
            var row = Array(0...b.count)
            for (i, x) in a.enumerated() {
                var next = [i + 1]
                for (j, y) in b.enumerated() {
                    next.append(min(next[j] + 1, row[j + 1] + 1, row[j] + (x == y ? 0 : 1)))
                }
                row = next
            }
            return row.last ?? 0
        }
        let ranked = cached.keys.compactMap { name -> (String, Double)? in
            let tokens = (words(name) + (aliases[name] ?? []).flatMap {
                words($0) + words(phonetic($0))
            }).filter { $0.count >= 3 }
            let score = tokens.flatMap { token in
                spoken.filter { $0.count >= 3 }.map { word in
                    1 - Double(distance(token, word)) / Double(max(token.count, word.count))
                }
            }.max() ?? 0
            return score >= 0.55 ? (name, score) : nil
        }
        return ranked.sorted { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }.prefix(10).map(\.0)
    }

    nonisolated private static func compactASCII(_ value: String) -> String {
        let latin = value.applyingTransform(.toLatin, reverse: false) ?? value
        let folded = latin.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        return folded
            .replacingOccurrences(of: "ph", with: "f")
            .filter { $0.isLetter || $0.isNumber }
    }

    nonisolated private static func editDistance(_ a: String, _ b: String) -> Int {
        let ac = Array(a), bc = Array(b)
        if ac.isEmpty { return bc.count }
        if bc.isEmpty { return ac.count }
        var row = Array(0...bc.count)
        for (i, x) in ac.enumerated() {
            var next = [i + 1]
            for (j, y) in bc.enumerated() {
                next.append(min(next[j] + 1, row[j + 1] + 1, row[j] + (x == y ? 0 : 1)))
            }
            row = next
        }
        return row.last ?? 0
    }

    nonisolated static func match(_ name: String, in candidates: [String]) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let exact = candidates.first(where: { $0.localizedCaseInsensitiveCompare(trimmed) == .orderedSame }) {
            return exact
        }
        var cleaned = trimmed
        for suffix in [" browser", " app", " application", " ब्राउज़र", " ऐप"] {
            if cleaned.lowercased().hasSuffix(suffix) {
                cleaned = String(cleaned.dropLast(suffix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        guard !cleaned.isEmpty else { return nil }
        if let stripped = candidates.first(where: { $0.localizedCaseInsensitiveCompare(cleaned) == .orderedSame }) {
            return stripped
        }
        let targetKey = compactASCII(cleaned)
        guard !targetKey.isEmpty else { return nil }
        let collapsed = candidates.filter { compactASCII($0) == targetKey }
        return collapsed.count == 1 ? collapsed[0] : nil
    }

    /// Deterministically resolve simple, unambiguous "open <installed app>" requests
    /// across English, Hindi, and Hinglish so small router models cannot misroute
    /// them to destructive system actions like close_all or shutdown.
    nonisolated static func explicitOpenApp(in text: String, candidates: [String]) -> String? {
        let words = text.components(separatedBy: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
            .filter { !$0.isEmpty }
        guard !words.isEmpty else { return nil }
        let lower = words.map { $0.lowercased() }
        let openVerbs: Set<String> = [
            "open", "launch", "start", "kholo", "khol", "kholna",
            "ओपन", "खोलो", "खोल", "खोलना", "चलाओ"
        ]
        let blocked: Set<String> = [
            "close", "quit", "exit", "kill", "shutdown", "shut", "down", "sleep",
            "logout", "log", "out", "restart", "reboot", "force", "wifi", "bluetooth",
            "volume", "brightness", "dark", "light", "lock", "screenshot", "screen",
            "wallpaper", "email", "draft", "send", "reminder", "alarm", "timer",
            "settings", "setting", "and", "then", "mein", "me", "ko", "par", "pe",
            "band", "all", "sab", "sabhi", "बंद", "शटडाउन", "स्लीप", "लॉगआउट",
            "रीस्टार्ट", "और", "फिर", "में", "पर", "सेटिंग", "सेटिंग्स",
            "स्क्रीनशॉट", "वॉलपेपर", "रिमाइंडर", "ईमेल", "भेजो", "डार्क", "लाइट",
            "लॉक", "आवाज़", "वॉल्यूम", "सभी", "सब"
        ]
        let fillers: Set<String> = openVerbs.union([
            "browser", "app", "application", "please", "the", "my",
            "karo", "kar", "do", "de", "karein", "kijiye",
            "ब्राउज़र", "ऐप", "करो", "कर", "दो", "करें", "कीजिए", "कृपया"
        ])
        guard lower.contains(where: { openVerbs.contains($0) }),
              !lower.contains(where: { blocked.contains($0) }) else { return nil }
        let targetWords = zip(words, lower).filter { !fillers.contains($0.1) }.map(\.0)
        guard (1...4).contains(targetWords.count) else { return nil }
        let phrase = targetWords.joined(separator: " ")
        if let direct = match(phrase, in: candidates) { return direct }
        let key = compactASCII(phrase)
        guard key.count >= 4 else { return nil }
        let ranked = candidates.compactMap { candidate -> (String, Double)? in
            let candidateKey = compactASCII(candidate)
            guard candidateKey.count >= 3 else { return nil }
            let maxLen = max(key.count, candidateKey.count)
            let score = 1.0 - Double(editDistance(key, candidateKey)) / Double(maxLen)
            return score >= 0.68 ? (candidate, score) : nil
        }.sorted { a, b in a.1 == b.1 ? a.0.count < b.0.count : a.1 > b.1 }
        guard let best = ranked.first else { return nil }
        if ranked.count > 1 && best.1 < 1.0 && (best.1 - ranked[1].1) < 0.08 { return nil }
        return best.0
    }

    nonisolated static func relatedNames(to name: String, candidates: [String]) -> [String] {
        let target = compactASCII(name)
        guard !target.isEmpty else { return [] }
        return candidates.compactMap { candidate -> (String, Double)? in
            let key = compactASCII(candidate)
            guard !key.isEmpty else { return nil }
            let distance = editDistance(target, key)
            var score = 1 - Double(distance) / Double(max(target.count, key.count))
            if key.contains(target) || target.contains(key) { score = max(score, 0.72) }
            return score >= 0.35 ? (candidate, score) : nil
        }.sorted { $0.1 == $1.1 ? $0.0 < $1.0 : $0.1 > $1.1 }.prefix(8).map(\.0)
    }

    static func location(_ name: String) -> URL? {
        refresh()
        guard let title = match(name, in: Array(cached.keys)) else { return nil }
        return cached[title]
    }

    static func open(_ name: String) async -> String {
        refresh()
        guard let title = match(name, in: Array(cached.keys)), let url = cached[title] else {
            return "ऐप का नाम स्पष्ट नहीं है। कृपया दोबारा बताइए।"
        }
        do {
            await VisibleAppActions.showSearch(name: title, icon: NSWorkspace.shared.icon(forFile: url.path))
            guard !Task.isCancelled else { return "कार्रवाई रद्द कर दी गई है।" }
            let app = try await NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
            await showCursor(for: app, caption: "खोल रहा हूँ · \(title)")
            return "\(title) open हो गया है।"
        } catch { return "\(title) खुल नहीं सका: \(error.localizedDescription)" }
    }

    private static func showCursor(for app: NSRunningApplication, caption: String) async {
        let cursor = CursorCompanion.shared
        var target: CGPoint?
        for _ in 0..<12 {
            target = cursor.windowCenter(for: app.processIdentifier)
            if target != nil { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        let point = target ?? CGEvent(source: nil)?.location ?? .zero
        await cursor.travel(to: point, caption: caption)
        cursor.finish()
    }

    static func close(_ name: String) async -> String {
        refresh()
        guard let title = match(name, in: Array(cached.keys)), let url = cached[title],
              let bundle = Bundle(url: url)?.bundleIdentifier,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundle).first else {
            return "वह ऐप अभी खुला नहीं है।"
        }
        guard app.processIdentifier != ProcessInfo.processInfo.processIdentifier else {
            return "MacPulse को बंद करने के लिए ऐप का Quit इस्तेमाल करें।"
        }
        guard !Task.isCancelled else { return "कार्रवाई रद्द कर दी गई है।" }
        guard await VisibleAppActions.closeWindow(of: app, title: title) else {
            return "\(title) का Close button उपलब्ध नहीं मिला। ऐप बंद नहीं किया।"
        }
        CursorCompanion.shared.finish()
        return "\(title) के window का Close button दबाया है।"
    }
}
