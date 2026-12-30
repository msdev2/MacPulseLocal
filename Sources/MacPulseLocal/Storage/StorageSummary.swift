import Foundation

struct StorageSummary: Codable {
    var date = Date()
    var categories: [String: Int64] = [:]
    var largeBytes: Int64 = 0
    var duplicateBytes: Int64 = 0

    static func save(inventory: [InventoryItem]? = nil, files: [ScanFile]? = nil) {
        let defaults = UserDefaults.standard
        var summary = defaults.data(forKey: "storageSummary").flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
        summary.date = Date()
        if let inventory {
            summary.categories = Dictionary(grouping: inventory, by: \.category).mapValues { $0.reduce(0) { $0 + $1.bytes } }
        }
        if let files {
            summary.largeBytes = files.reduce(0) { $0 + $1.bytes }
            summary.duplicateBytes = files.filter { $0.duplicateGroup != nil }.reduce(0) { $0 + $1.bytes }
        }
        if let data = try? JSONEncoder().encode(summary) {
            defaults.set(data, forKey: "storageSummary")
            var history = loadHistory()
            history.insert(summary, at: 0)
            if history.count > 20 { history.removeLast(history.count - 20) }
            defaults.set(try? JSONEncoder().encode(history), forKey: "storageHistory")
        }
    }

    static func loadHistory() -> [Self] {
        guard let data = UserDefaults.standard.data(forKey: "storageHistory") else { return [] }
        return (try? JSONDecoder().decode([Self].self, from: data)) ?? []
    }
}
