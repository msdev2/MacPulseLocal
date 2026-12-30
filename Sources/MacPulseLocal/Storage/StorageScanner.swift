import Foundation
import CryptoKit

struct ScanFile: Identifiable, Codable {
    let url: URL
    let bytes: Int64
    let duplicateGroup: String?
    var id: URL { url }
}

enum StorageScanner {
    static func fingerprint(_ url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var hash = SHA256()
        do {
            while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
                hash.update(data: chunk)
            }
            return hash.finalize().map { String(format: "%02x", $0) }.joined()
        } catch { return nil }
    }
    // Only regular files beneath the folder explicitly selected by the user.
    static func scan(root: URL, minimum: Int64, excluded: Set<String> = []) async throws -> [ScanFile] {
        let worker = Task.detached(priority: .utility) { () throws -> [ScanFile] in
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
            guard let entries = FileManager.default.enumerator(at: root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles, .skipsPackageDescendants]) else {
                throw CocoaError(.fileReadNoPermission)
            }
            var files: [(URL, Int64)] = []
            while let url = entries.nextObject() as? URL {
                try Task.checkCancellation()
                if excluded.contains(url.standardizedFileURL.path) {
                    entries.skipDescendants()
                    continue
                }
                guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true,
                      values.isSymbolicLink != true, let size = values.fileSize, size > 0 else { continue }
                files.append((url, Int64(size)))
            }
            let groups = Dictionary(grouping: files, by: { $0.1 })
            var hashes: [String: [URL]] = [:]
            for (_, group) in groups where group.count > 1 {
                for (url, _) in group {
                    try Task.checkCancellation()
                    guard let handle = try? FileHandle(forReadingFrom: url) else { continue }
                    defer { try? handle.close() }
                    var hash = SHA256()
                    do {
                        while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
                            try Task.checkCancellation()
                            hash.update(data: chunk)
                        }
                    } catch {
                        if Task.isCancelled { throw CancellationError() }
                        continue
                    }
                    let digest = hash.finalize().map { String(format: "%02x", $0) }.joined()
                    hashes[digest, default: []].append(url)
                }
            }
            let duplicates = Dictionary(uniqueKeysWithValues: hashes.filter { $0.value.count > 1 }.flatMap { key, urls in urls.map { ($0, key) } })
            return files.compactMap { url, size -> ScanFile? in
                guard size >= minimum || duplicates[url] != nil else { return nil }
                return ScanFile(url: url, bytes: size, duplicateGroup: duplicates[url])
            }.sorted { $0.bytes > $1.bytes }
        }
        return try await withTaskCancellationHandler {
            try await worker.value
        } onCancel: {
            worker.cancel()
        }
    }
}
