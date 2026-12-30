import AppKit

enum WebDestinations {
    private static let sites: [(names: [String], url: String)] = [
        (["gmail", "जीमेल", "जी मेल", "जिमेल"], "https://mail.google.com/"),
        (["google drive", "gdrive", "गूगल ड्राइव"], "https://drive.google.com/"),
        (["google calendar", "गूगल कैलेंडर"], "https://calendar.google.com/"),
        (["youtube", "यूट्यूब"], "https://www.youtube.com/"),
        (["facebook", "facebook.com", "फेसबुक", "फ़ेसबुक"], "https://www.facebook.com/"),
        (["google docs", "गूगल डॉक्स"], "https://docs.google.com/"),
        (["google sheets", "गूगल शीट्स"], "https://sheets.google.com/"),
        (["google", "गूगल"], "https://www.google.com/")
    ]

    static func destination(for input: String) -> URL? {
        let name = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return nil }
        if let site = sites.first(where: { $0.names.contains(where: {
            $0.caseInsensitiveCompare(name) == .orderedSame
        }) }) { return URL(string: site.url) }
        let address = name.contains("://") ? name : "https://" + name
        guard !name.contains(where: { $0.isWhitespace }), let url = URL(string: address),
              url.scheme?.lowercased() == "https", url.host?.contains(".") == true,
              url.user == nil, url.password == nil else { return nil }
        return url
    }

    // Resolve simple requests to open a web service. Leave compound tasks to
    // the intent router so that opening Gmail cannot swallow an email request.
    static func openingURL(in text: String) -> URL? {
        let lower = text.lowercased()
        let fillers: Set<String> = ["open", "launch", "visit", "show", "please", "the", "website",
            "site", "browser", "in", "on", "app", "for", "karo", "kar", "do", "de", "khol",
            "kholo", "kholna", "mein", "me", "ko", "ओपन", "खोलो", "खोल", "खोलना", "करो",
            "कर", "दो", "में", "को", "पर", "ब्राउज़र", "चला", "चलाओ"]
        let openWords: Set<String> = ["open", "launch", "visit", "ओपन", "खोलो", "खोल", "खोलना", "khol", "kholo", "kholna", "चला", "चलाओ"]
        for site in sites {
            for name in site.names {
                let pattern = #"(?<![\p{L}\p{M}\p{N}])"# + NSRegularExpression.escapedPattern(for: name) + #"(?![\p{L}\p{M}\p{N}])"#
                guard let range = lower.range(of: pattern, options: .regularExpression) else { continue }
                var remainder = lower
                remainder.replaceSubrange(range, with: " ")
                let words = remainder.components(separatedBy: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
                    .filter { !$0.isEmpty }
                guard words.contains(where: { openWords.contains($0) }),
                      words.allSatisfy({ fillers.contains($0) }) else { continue }
                return URL(string: site.url)
            }
        }
        return nil
    }

    static func requestedApp(in text: String) -> String? {
        let words = text.components(separatedBy: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
            .filter { !$0.isEmpty }
        let lower = words.map { $0.lowercased() }
        let verbs: Set<String> = ["open", "launch", "kholo", "khol", "kholna", "ओपन", "खोलो", "खोल", "खोलना"]
        let fillers: Set<String> = ["open", "launch", "kholo", "khol", "kholna", "ओपन", "खोलो", "खोल", "खोलना",
            "karo", "kar", "do", "de", "ko", "mein", "me", "please", "the", "app", "application", "browser",
            "करो", "कर", "दो", "को", "में"]
        let compound: Set<String> = ["and", "then", "with", "for", "to", "और", "फिर", "mein", "email", "compose", "send"]
        guard lower.contains(where: { verbs.contains($0) }),
              !lower.contains(where: { compound.contains($0) }) else { return nil }
        let name = zip(words, lower).filter { !fillers.contains($0.1) }.map(\.0)
        guard (1...6).contains(name.count) else { return nil }
        let result = name.joined(separator: " ")
        guard !["settings", "सेटिंग्स", "सेटिंग", "screenshot", "clipboard"].contains(result.lowercased()) else { return nil }
        return result
    }

    static func searchURL(for name: String) -> URL? {
        var components = URLComponents(string: "https://www.google.com/search")
        components?.queryItems = [URLQueryItem(name: "q", value: name)]
        return components?.url
    }

    static func searchURL(for query: String, site: String?) -> URL? {
        let name = (site ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return searchURL(for: query) }
        guard let destination = destination(for: name), let host = destination.host else { return nil }
        if host == "youtube.com" || host.hasSuffix(".youtube.com") {
            var components = URLComponents(string: "https://www.youtube.com/results")
            components?.queryItems = [URLQueryItem(name: "search_query", value: query)]
            return components?.url
        }
        return searchURL(for: "site:\(host) \(query)")
    }

    @MainActor
    static func open(_ url: URL, browserURL: URL? = nil) async -> String {
        if let browserURL {
            do {
                _ = try await NSWorkspace.shared.open([url], withApplicationAt: browserURL,
                                                       configuration: NSWorkspace.OpenConfiguration())
                return "Website browser mein open kar di hai."
            } catch { return "Website open nahi ho saki: \(error.localizedDescription)" }
        }
        return NSWorkspace.shared.open(url) ? "Website browser mein open kar di hai." : "Website open nahi ho saki."
    }
}
