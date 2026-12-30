import Foundation

struct DuplicateScanCache: Codable {
    let root: URL
    let bookmark: Data?
    let date: Date
    let files: [ScanFile]

    private static var location: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "MacPulse Local/duplicate-scan.json")
    }
    static func load() -> Self? {
        loadAll().first
    }
    static func loadAll() -> [Self] {
        guard let data = try? Data(contentsOf: location) else { return [] }
        if let scans = try? JSONDecoder().decode([Self].self, from: data) { return scans }
        if let scan = try? JSONDecoder().decode(Self.self, from: data) { return [scan] }
        return []
    }
    static func save(root: URL, files: [ScanFile]) {
        let bookmark = try? root.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        let cache = Self(root: root, bookmark: bookmark, date: Date(), files: files)
        var scans = loadAll().filter { $0.root.standardizedFileURL != root.standardizedFileURL }
        scans.insert(cache, at: 0)
        guard let data = try? JSONEncoder().encode(Array(scans.prefix(8))) else { return }
        try? FileManager.default.createDirectory(at: location.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: location, options: .atomic)
    }
    func resolvedRoot() -> URL {
        guard let bookmark else { return root }
        var stale = false
        return (try? URL(resolvingBookmarkData: bookmark, options: [.withSecurityScope],
                         relativeTo: nil, bookmarkDataIsStale: &stale)) ?? root
    }
}
