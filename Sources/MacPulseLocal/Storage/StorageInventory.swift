import Foundation
import CoreServices
import Darwin

struct InventoryItem: Identifiable {
    let url: URL
    let category: String
    let bytes: Int64
    let ageDays: Int?
    let estimated: Bool
    var id: URL { url }
}

@MainActor
enum InventoryCache {
    static var items: [InventoryItem]?
}

enum StorageInventory {
    /// Fast, symlink-safe disk usage calculation using Darwin's `fts`.
    /// Avoids per-file Swift `URL`/`resourceValues` allocations and respects a
    /// deadline so huge or protected folders never stall the Storage Cleaner UI.
    nonisolated static func fastSize(at url: URL, excluded: Set<String> = [], deadline: Date? = nil) -> (bytes: Int64, truncated: Bool) {
        let path = url.standardizedFileURL.path
        var st = stat()
        guard lstat(path, &st) == 0 else { return (0, false) }
        let mode = st.st_mode & S_IFMT
        if mode == S_IFLNK { return (0, false) }
        if mode != S_IFDIR {
            let allocated = Int64(st.st_blocks) * 512
            return (allocated > 0 ? allocated : Int64(st.st_size), false)
        }
        guard let cPath = strdup(path) else { return (0, false) }
        defer { free(cPath) }
        var paths: [UnsafeMutablePointer<CChar>?] = [cPath, nil]
        let options = FTS_PHYSICAL | FTS_XDEV | FTS_NOCHDIR
        guard let fts = fts_open(&paths, options, nil) else { return (0, false) }
        defer { fts_close(fts) }

        var total: Int64 = 0
        var seen = 0
        let checkExcluded = !excluded.isEmpty
        while let entry = fts_read(fts) {
            seen &+= 1
            if (seen & 0x3FF) == 0 {
                if Task.isCancelled { return (total, true) }
                if let deadline, Date() >= deadline { return (total, true) }
            }
            let info = Int32(entry.pointee.fts_info)
            if info == FTS_D {
                if checkExcluded, let rawPath = entry.pointee.fts_path,
                   excluded.contains(String(cString: rawPath)) {
                    fts_set(fts, entry, FTS_SKIP)
                }
                continue
            }
            if info == FTS_F, let statPtr = entry.pointee.fts_statp {
                let allocated = Int64(statPtr.pointee.st_blocks) * 512
                total += allocated > 0 ? allocated : Int64(statPtr.pointee.st_size)
            }
        }
        return (total, false)
    }

    static func projectBloat(in root: URL, excluded: Set<String> = []) async -> [InventoryItem] {
        await Task.detached(priority: .utility) {
            let names: Set<String> = ["node_modules", "vendor", ".dart_tool", "build"]
            let keys: Set<URLResourceKey> = [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]
            guard let entries = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys),
                options: [.skipsPackageDescendants]) else { return [] }
            var result: [InventoryItem] = []
            while let url = entries.nextObject() as? URL {
                if Task.isCancelled { return result }
                if excluded.contains(url.standardizedFileURL.path) { entries.skipDescendants(); continue }
                guard let values = try? url.resourceValues(forKeys: keys), values.isSymbolicLink != true,
                      values.isDirectory == true else { continue }
                if [".git", ".svn"].contains(url.lastPathComponent) { entries.skipDescendants(); continue }
                guard names.contains(url.lastPathComponent) else { continue }
                entries.skipDescendants()
                guard let date = values.contentModificationDate else { continue }
                let age = max(0, Int(Date().timeIntervalSince(date) / 86400))
                guard age >= 30 else { continue }
                let (bytes, _) = fastSize(at: url, excluded: excluded, deadline: Date().addingTimeInterval(6))
                result.append(InventoryItem(url: url, category: "Project Bloat", bytes: bytes, ageDays: age, estimated: true))
            }
            return result
        }.value
    }

    static func scan(
        excluded: Set<String> = [],
        onProgress: (@Sendable (String, [InventoryItem]) -> Void)? = nil
    ) async -> [InventoryItem] {
        let worker = Task.detached(priority: .utility) { () -> [InventoryItem] in
            let home = FileManager.default.homeDirectoryForCurrentUser
            let roots: [(URL, String)] = [
                (home.appending(path: "Applications"), "Apps"),
                (URL(fileURLWithPath: "/Applications"), "Apps"),
                (home.appending(path: ".ollama/models"), "Ollama Models"),
                (home.appending(path: "Library/Developer/Xcode/DerivedData"), "Developer"),
                (home.appending(path: ".npm"), "Developer"),
                (home.appending(path: ".cache"), "Developer"),
                (home.appending(path: ".gradle"), "Developer"),
                (home.appending(path: "Library/Caches"), "Caches"),
                (home.appending(path: "Downloads"), "Downloads")
            ]
            var result: [InventoryItem] = []
            for (root, category) in roots {
                if Task.isCancelled { break }
                onProgress?(category, result)
                guard let children = try? FileManager.default.contentsOfDirectory(
                    at: root,
                    includingPropertiesForKeys: [.isSymbolicLinkKey, .contentModificationDateKey, .contentAccessDateKey],
                    options: [.skipsHiddenFiles]
                ) else { continue }
                var rootItems: [InventoryItem] = []
                for child in children {
                    if Task.isCancelled { break }
                    let childPath = child.standardizedFileURL.path
                    if excluded.contains(childPath) { continue }
                    if category == "Apps" && child.pathExtension != "app" { continue }
                    let attributes = try? child.resourceValues(forKeys: [.isSymbolicLinkKey, .contentModificationDateKey, .contentAccessDateKey])
                    guard attributes?.isSymbolicLink != true else { continue }
                    let (bytes, truncated) = fastSize(at: child, excluded: excluded, deadline: Date().addingTimeInterval(4))
                    var used: Date?
                    if category == "Apps", let item = MDItemCreate(kCFAllocatorDefault, child.path as CFString) {
                        used = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
                    }
                    let date = used ?? (category == "Apps" ? attributes?.contentAccessDate : nil) ?? attributes?.contentModificationDate
                    let age = date.map { max(0, Int(Date().timeIntervalSince($0) / 86400)) }
                    if category == "Downloads" {
                        let installer = ["dmg", "pkg", "zip"].contains(child.pathExtension.lowercased())
                        if bytes < 200_000_000 && !(installer && (age ?? 0) >= 14) { continue }
                    }
                    rootItems.append(InventoryItem(
                        url: child,
                        category: category,
                        bytes: bytes,
                        ageDays: age,
                        estimated: used == nil || truncated
                    ))
                }
                result.append(contentsOf: rootItems)
                result.sort { $0.bytes > $1.bytes }
                onProgress?(category, result)
            }
            return result
        }
        return await withTaskCancellationHandler {
            await worker.value
        } onCancel: {
            worker.cancel()
        }
    }
}
