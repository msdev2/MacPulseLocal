import AppKit
import ImageIO

private struct WallpaperCandidate: Identifiable {
    let id = UUID()
    let title: String
    let source: String
    let url: URL
    let thumbnail: NSImage
}

private final class WallpaperRedirectGuard: NSObject, URLSessionTaskDelegate {
    static func publicURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https", let host = url.host?.lowercased(),
              host.contains("."), !host.contains(":"), !host.hasSuffix(".local"),
              !host.hasSuffix(".internal"), !host.hasSuffix(".localhost"),
              host.range(of: #"^[0-9.]+$"#, options: .regularExpression) == nil else { return false }
        return url.user == nil && url.password == nil
    }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(request.url.map(Self.publicURL) == true ? request : nil)
    }
}

@MainActor
final class WallpaperService {
    static let shared = WallpaperService()
    private var running = false
    private let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 20
        config.httpAdditionalHeaders = [
            "User-Agent": "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15",
            "Accept-Language": "en-US,en;q=0.9"
        ]
        return URLSession(configuration: config, delegate: WallpaperRedirectGuard(), delegateQueue: nil)
    }()

    private struct SteamSearch: Decodable {
        struct Item: Decodable { let id: Int; let name: String }
        let items: [Item]
    }
    private struct SteamDetails: Decodable {
        struct Detail: Decodable {
            struct Shot: Decodable { let path_full: String; let path_thumbnail: String }
            let name: String
            let screenshots: [Shot]?
        }
        let success: Bool
        let data: Detail?
    }
    private struct Commons: Decodable {
        struct Query: Decodable {
            struct Page: Decodable {
                struct Info: Decodable {
                    let url: String
                    let thumburl: String?
                    let width: Int
                    let height: Int
                    let mime: String
                }
                let title: String
                let imageinfo: [Info]?
            }
            let pages: [Page]
        }
        let query: Query?
    }
    private struct Wikipedia: Decodable {
        struct Query: Decodable {
            struct Page: Decodable {
                struct Image: Decodable { let source: String }
                let title: String
                let original: Image?
                let thumbnail: Image?
            }
            let pages: [Page]
        }
        let query: Query?
    }

    func run(query input: String, source: String, restore shouldRestore: Bool) async throws -> String {
        guard !running else { return "Wallpaper का काम पहले से चल रहा है। खुले picker को देखें।" }
        running = true
        defer { running = false }
        try Task.checkCancellation()
        if shouldRestore { return restore() }
        let query = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return "किस विषय का wallpaper चाहिए, बताइए।" }
        let searchTerm = query.lowercased() == "natural" ? "nature landscape" : query
        let data: Data
        if let local = await Task.detached(priority: .utility, operation: { Self.localImage(for: query) }).value,
           let bytes = try? Data(contentsOf: local, options: .mappedIfSafe), imageScore(bytes) != nil {
            data = bytes
        } else if let bytes = await bingImage(for: searchTerm) {
            data = bytes
        } else if let bytes = await googleImage(for: searchTerm) {
            data = bytes
        } else {
            var candidates: [WallpaperCandidate] = []
            if source == "game" { candidates = (try? await steam(query)) ?? [] }
            if candidates.isEmpty && source == "movie" { candidates = (try? await wikipedia(query)) ?? [] }
            if candidates.isEmpty { candidates = (try? await commons(searchTerm)) ?? [] }
            var found: Data?
            for candidate in candidates {
                try Task.checkCancellation()
                if let bytes = try? await fetch(candidate.url, limit: 40_000_000), imageScore(bytes) != nil {
                    found = bytes
                    break
                }
            }
            guard let found else {
                if let fallbackSearch = try? endpoint("https://www.google.com/search", [
                    .init(name: "udm", value: "2"), .init(name: "q", value: searchTerm + " desktop wallpaper 4k")
                ]) {
                    _ = NSWorkspace.shared.open(fallbackSearch)
                }
                return "“\(query)” का wallpaper auto-download नहीं हो सका — Google Images खोल दिया है।"
            }
            data = found
        }
        try Task.checkCancellation()
        guard data.count <= 40_000_000, let bitmap = NSBitmapImageRep(data: data),
              bitmap.pixelsWide >= 400, bitmap.pixelsHigh >= 300,
              let jpeg = bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.95]) else {
            return "यह image wallpaper के लिए सही नहीं है।"
        }
        let folder = FileManager.default.homeDirectoryForCurrentUser.appending(path: "Pictures/MacPulse Wallpapers")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = query.components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.joined(separator: "-").prefix(80)
        let file = folder.appending(path: "\(name)-\(UUID().uuidString).jpg")
        try jpeg.write(to: file, options: .atomic)
        var previous: [String: String] = [:]
        for screen in NSScreen.screens {
            if let url = NSWorkspace.shared.desktopImageURL(for: screen) { previous[screenID(screen)] = url.path }
        }
        UserDefaults.standard.set(previous, forKey: "previousWallpaperPaths")
        var count = 0
        for screen in NSScreen.screens {
            if (try? NSWorkspace.shared.setDesktopImageURL(file, for: screen, options: [:])) != nil { count += 1 }
        }
        return count > 0 ? "\(count) display पर wallpaper बदल दिया है।" : "Wallpaper बदल नहीं सका।"
    }

    private func screenID(_ screen: NSScreen) -> String {
        String(describing: screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] ?? "")
    }

    private func restore() -> String {
        guard let paths = UserDefaults.standard.dictionary(forKey: "previousWallpaperPaths") as? [String: String],
              !paths.isEmpty else { return "पिछला wallpaper उपलब्ध नहीं है।" }
        var count = 0
        for screen in NSScreen.screens {
            if let path = paths[screenID(screen)],
               (try? NSWorkspace.shared.setDesktopImageURL(URL(fileURLWithPath: path), for: screen, options: [:])) != nil { count += 1 }
        }
        return count > 0 ? "पिछला wallpaper वापस लगा दिया है।" : "पिछला wallpaper restore नहीं हो सका।"
    }

    private func fetch(_ url: URL, limit: Int) async throws -> Data {
        guard WallpaperRedirectGuard.publicURL(url) else { throw URLError(.unsupportedURL) }
        let (data, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= limit else { throw URLError(.badServerResponse) }
        return data
    }

    private func endpoint(_ base: String, _ params: [URLQueryItem]) throws -> URL {
        guard var components = URLComponents(string: base) else { throw URLError(.badURL) }
        components.queryItems = params
        guard let url = components.url else { throw URLError(.badURL) }
        return url
    }

    private nonisolated static func normalized(_ text: String) -> String {
        text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).joined()
    }

    private nonisolated static func dimensions(_ data: CFTypeRef) -> (Int, Int)? {
        let source: CGImageSource?
        if let url = data as? URL { source = CGImageSourceCreateWithURL(url as CFURL, nil) }
        else if let bytes = data as? Data { source = CGImageSourceCreateWithData(bytes as CFData, nil) }
        else { return nil }
        guard let source, let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else { return nil }
        return (width, height)
    }

    private nonisolated static func quality(_ dimensions: (Int, Int)?) -> Double? {
        guard let (width, height) = dimensions, width >= 1024, height >= 600, width >= height else { return nil }
        let ratio = Double(width) / Double(height)
        return min(Double(width * height) / 1_000_000, 8) - abs(ratio - 1.6) * 3
    }

    private func imageScore(_ data: Data) -> Double? {
        Self.quality(Self.dimensions(data as CFData))
    }

    private nonisolated static func localImage(for query: String) -> URL? {
        let needle = normalized(query)
        guard !needle.isEmpty else { return nil }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let roots = ["Pictures/MacPulse Wallpapers", "Pictures", "Downloads", "Desktop"]
        let extensions: Set<String> = ["jpg", "jpeg", "png", "webp", "heic", "tiff"]
        var best: (URL, Double)?
        var visited = 0
        for root in roots {
            guard let files = FileManager.default.enumerator(at: home.appending(path: root),
                includingPropertiesForKeys: [.isRegularFileKey], options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
            for case let url as URL in files {
                visited += 1
                if visited > 25000 { break }
                guard extensions.contains(url.pathExtension.lowercased()),
                      normalized(url.deletingPathExtension().lastPathComponent).contains(needle),
                      let score = quality(dimensions(url as CFURL)) else { continue }
                if best == nil || score > best!.1 { best = (url, score) }
            }
        }
        return best?.0
    }

    private func googleImage(for query: String) async -> Data? {
        guard let search = try? endpoint("https://www.google.com/search", [
            .init(name: "udm", value: "2"), .init(name: "q", value: query + " desktop wallpaper 4k")]),
              let htmlData = try? await fetch(search, limit: 8_000_000),
              var html = String(data: htmlData, encoding: .utf8) else { return nil }
        html = html.replacingOccurrences(of: #"\/"#, with: "/")
            .replacingOccurrences(of: #"\u003d"#, with: "=")
            .replacingOccurrences(of: #"\u0026"#, with: "&")
            .replacingOccurrences(of: "&amp;", with: "&")
        guard let regex = try? NSRegularExpression(pattern: #"https://[^"'\s<>\\\]]+?\.(?:jpg|jpeg|png|webp)(?:\?[^"'\s<>\\\]]*)?"#, options: .caseInsensitive) else { return nil }
        let range = NSRange(html.startIndex..., in: html)
        let queryWords = query.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init).filter { $0.count >= 3 }
        var matched: [URL] = []
        var fallback: [URL] = []
        var seen = Set<String>()
        for match in regex.matches(in: html, range: range) {
            guard let r = Range(match.range, in: html), let url = URL(string: String(html[r])),
                  let host = url.host?.lowercased(), host.contains("."),
                  host.range(of: #"^[0-9.]+$"#, options: .regularExpression) == nil,
                  !host.hasSuffix(".local"), !host.hasSuffix(".internal"),
                  !host.contains("google."), !host.hasSuffix(".gstatic.com"),
                  !host.hasSuffix(".googleusercontent.com"), seen.insert(url.absoluteString).inserted else { continue }
            let lowerURL = url.absoluteString.lowercased()
            if !queryWords.isEmpty && queryWords.contains(where: { lowerURL.contains($0) }) {
                matched.append(url)
            } else if fallback.count < 8 {
                fallback.append(url)
            }
            if matched.count == 10 { break }
        }
        let urls = matched.isEmpty ? fallback : Array(matched.prefix(10))
        guard !urls.isEmpty else { return nil }
        let results = await withTaskGroup(of: (Int, Data?).self, returning: [(Int, Data)].self) { group in
            for (index, url) in urls.enumerated() {
                group.addTask { [self] in (index, try? await fetch(url, limit: 40_000_000)) }
            }
            var result: [(Int, Data)] = []
            for await (index, bytes) in group { if let bytes { result.append((index, bytes)) } }
            return result
        }
        return results.compactMap { index, bytes -> (Double, Data)? in
            guard let score = imageScore(bytes) else { return nil }
            let lowerURL = urls[index].absoluteString.lowercased()
            let hits = Double(queryWords.filter { lowerURL.contains($0) }.count)
            return (score + hits * 1.5 - Double(index) * 0.15, bytes)
        }.max(by: { $0.0 < $1.0 })?.1
    }

    private func bingImage(for query: String) async -> Data? {
        guard let search = try? endpoint("https://www.bing.com/images/search", [
            .init(name: "q", value: query + " desktop wallpaper")]),
              let bytes = try? await fetch(search, limit: 5_000_000),
              let html = String(data: bytes, encoding: .utf8),
              let regex = try? NSRegularExpression(pattern: #"\bm="([^"]+)""#) else { return nil }
        let matches = regex.matches(in: html, range: NSRange(html.startIndex..., in: html))
        let queryWords = query.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        var entries: [(URL, Double)] = []
        var seen = Set<String>()
        for match in matches {
            guard let range = Range(match.range(at: 1), in: html) else { continue }
            let json = String(html[range]).replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&#39;", with: "'")
                .replacingOccurrences(of: "&#x27;", with: "'")
                .replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
            guard let item = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any],
                  let address = item["murl"] as? String, let url = URL(string: address),
                  WallpaperRedirectGuard.publicURL(url), seen.insert(address).inserted else { continue }
            let description = ((item["t"] as? String ?? "") + " " +
                (item["desc"] as? String ?? "") + " " + address).lowercased()
            let hits = queryWords.filter { description.contains($0) }.count
            let relevance = Double(hits) / Double(max(queryWords.count, 1))
            entries.append((url, relevance * 5 - Double(entries.count) * 0.08))
            if entries.count == 12 { break }
        }
        let ranked = entries.sorted { $0.1 > $1.1 }.prefix(8)
        return await withTaskGroup(of: (Double, Data?).self, returning: Data?.self) { group in
            for (url, relevance) in ranked {
                group.addTask { [self] in
                    guard let data = try? await fetch(url, limit: 40_000_000),
                          let quality = await imageScore(data) else { return (0, nil) }
                    return (relevance + quality, data)
                }
            }
            var best: (Double, Data)?
            for await (score, data) in group {
                if let data, best == nil || score > best!.0 { best = (score, data) }
            }
            return best?.1
        }
    }

    private func steam(_ query: String) async throws -> [WallpaperCandidate] {
        let search = try endpoint("https://store.steampowered.com/api/storesearch/", [
            .init(name: "term", value: query), .init(name: "l", value: "english"), .init(name: "cc", value: "US")])
        let results = try JSONDecoder().decode(SteamSearch.self, from: await fetch(search, limit: 2_000_000))
        var images: [(String, URL, URL)] = []
        for item in results.items.prefix(2) {
            let url = try endpoint("https://store.steampowered.com/api/appdetails", [
                .init(name: "appids", value: String(item.id)), .init(name: "filters", value: "name,screenshots")])
            guard let data = try? await fetch(url, limit: 5_000_000),
                  let details = try? JSONDecoder().decode([String: SteamDetails].self, from: data)[String(item.id)],
                  details.success, let shots = details.data?.screenshots else { continue }
            for shot in shots.prefix(6) {
                if let full = URL(string: shot.path_full), let thumb = URL(string: shot.path_thumbnail),
                   steamHost(full), steamHost(thumb) { images.append((item.name, full, thumb)) }
            }
        }
        return await thumbnails(images, source: "Steam")
    }

    private func steamHost(_ url: URL) -> Bool {
        let host = url.host?.lowercased() ?? ""
        return url.scheme == "https" && (host.hasSuffix(".steamstatic.com") || host.hasSuffix(".akamaihd.net") || host == "steamcdn-a.akamaihd.net")
    }

    private func commons(_ query: String) async throws -> [WallpaperCandidate] {
        let url = try endpoint("https://commons.wikimedia.org/w/api.php", [
            .init(name: "action", value: "query"), .init(name: "generator", value: "search"),
            .init(name: "gsrsearch", value: query), .init(name: "gsrnamespace", value: "6"),
            .init(name: "gsrlimit", value: "20"), .init(name: "prop", value: "imageinfo"),
            .init(name: "iiprop", value: "url|size|mime"), .init(name: "iiurlwidth", value: "400"),
            .init(name: "format", value: "json"), .init(name: "formatversion", value: "2")])
        let result = try JSONDecoder().decode(Commons.self, from: await fetch(url, limit: 5_000_000))
        let images: [(String, URL, URL)] = (result.query?.pages ?? []).compactMap { page in
            guard let info = page.imageinfo?.first, info.width >= 1024, info.height >= 600,
                  ["image/jpeg", "image/png", "image/webp"].contains(info.mime),
                  let full = URL(string: info.url), let thumb = URL(string: info.thumburl ?? info.url),
                  full.host == "upload.wikimedia.org", thumb.host == "upload.wikimedia.org" else { return nil }
            return (page.title.replacingOccurrences(of: "File:", with: "").replacingOccurrences(of: "_", with: " "), full, thumb)
        }
        return await thumbnails(Array(images.prefix(12)), source: "Wikimedia Commons")
    }

    private func wikipedia(_ query: String) async throws -> [WallpaperCandidate] {
        let url = try endpoint("https://en.wikipedia.org/w/api.php", [
            .init(name: "action", value: "query"), .init(name: "generator", value: "search"),
            .init(name: "gsrsearch", value: query + " film"), .init(name: "gsrnamespace", value: "0"),
            .init(name: "gsrlimit", value: "5"), .init(name: "prop", value: "pageimages"),
            .init(name: "piprop", value: "original|thumbnail"), .init(name: "pithumbsize", value: "500"),
            .init(name: "format", value: "json"), .init(name: "formatversion", value: "2")])
        let result = try JSONDecoder().decode(Wikipedia.self, from: await fetch(url, limit: 3_000_000))
        let images: [(String, URL, URL)] = (result.query?.pages ?? []).compactMap { page in
            guard let full = URL(string: page.original?.source ?? page.thumbnail?.source ?? ""),
                  let thumb = URL(string: page.thumbnail?.source ?? full.absoluteString),
                  full.host == "upload.wikimedia.org", thumb.host == "upload.wikimedia.org" else { return nil }
            return (page.title, full, thumb)
        }
        return await thumbnails(images, source: "Wikipedia")
    }

    private func thumbnails(_ entries: [(String, URL, URL)], source: String) async -> [WallpaperCandidate] {
        let selected = Array(entries.prefix(12))
        let data = await withTaskGroup(of: (Int, Data?).self, returning: [Int: Data].self) { group in
            for (index, entry) in selected.enumerated() {
                group.addTask { [self] in (index, try? await fetch(entry.2, limit: 3_000_000)) }
            }
            var images: [Int: Data] = [:]
            for await (index, bytes) in group { if let bytes { images[index] = bytes } }
            return images
        }
        return selected.enumerated().compactMap { index, entry in
            guard let bytes = data[index], let image = NSImage(data: bytes) else { return nil }
            return WallpaperCandidate(title: entry.0, source: source, url: entry.1, thumbnail: image)
        }
    }
}
