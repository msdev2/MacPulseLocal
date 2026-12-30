import Foundation
import CryptoKit

struct ModelTrashPlan {
    let model: OllamaModel
    let files: [URL]
    let bytes: Int64
}

struct ModelRestoreEntry: Codable {
    let original: URL
    let trash: URL
}

enum OllamaModelManager {
    private static var root: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: ".ollama/models")
    }
    private static let ledgerKey = "modelTrashRestoreEntries"

    static func plan(_ model: OllamaModel, client: OllamaClient) async throws -> ModelTrashPlan {
        guard let rawDigest = model.digest else { throw OllamaError.invalidResponse }
        func normalized(_ digest: String) -> String {
            digest.hasPrefix("sha256:") ? digest : "sha256:" + digest
        }
        let digest = normalized(rawDigest)
        let (runningData, response) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:11434/api/ps")!)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let running = try JSONSerialization.jsonObject(with: runningData) as? [String: Any],
              let active = running["models"] as? [[String: Any]] else { throw OllamaError.invalidResponse }
        guard !active.contains(where: { ($0["digest"] as? String).map(normalized) == digest || ($0["name"] as? String) == model.name }) else {
            throw NSError(domain: "MacPulse", code: 1, userInfo: [NSLocalizedDescriptionKey: "Model abhi loaded hai. Ollama mein unload karke dobara try karein."])
        }
        let manifests = root.appending(path: "manifests")
        var enumerationError: Error?
        guard manifests.resolvingSymlinksInPath().path == manifests.standardizedFileURL.path,
              let entries = FileManager.default.enumerator(at: manifests, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey],
                  errorHandler: { _, error in enumerationError = error; return false }) else { throw OllamaError.invalidResponse }
        var records: [(URL, Set<String>)] = []
        while let url = entries.nextObject() as? URL {
            let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isSymbolicLink != true else { throw OllamaError.invalidResponse }
            guard values.isRegularFile == true else { continue }
            let data = try Data(contentsOf: url)
            let hash = "sha256:" + SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
            let json = try JSONSerialization.jsonObject(with: data)
            var refs: Set<String> = []
            func collect(_ value: Any) {
                if let dict = value as? [String: Any] {
                    for (key, child) in dict {
                        if key == "digest", let s = child as? String { refs.insert(s) }
                        else { collect(child) }
                    }
                } else if let array = value as? [Any] { array.forEach(collect) }
            }
            collect(json)
            guard !refs.isEmpty else { throw OllamaError.invalidResponse }
            records.append((url, refs.union([hash])))
        }
        if let enumerationError { throw enumerationError }
        let candidates = records.filter { $0.1.contains(digest) && (try? Data(contentsOf: $0.0)).map {
            "sha256:" + SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() == digest
        } == true }
        guard candidates.count == 1, let candidate = candidates.first else { throw OllamaError.invalidResponse }
        let shared = records.filter { $0.0 != candidate.0 }.reduce(into: Set<String>()) { $0.formUnion($1.1) }
        let unique = candidate.1.subtracting(shared).subtracting([digest])
        var files = [candidate.0]
        for ref in unique {
            guard ref.range(of: #"^sha256:[0-9a-f]{64}$"#, options: .regularExpression) != nil else { throw OllamaError.invalidResponse }
            let blob = root.appending(path: "blobs/" + ref.replacingOccurrences(of: ":", with: "-"))
            let values = try blob.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true,
                  blob.resolvingSymlinksInPath().path == blob.standardizedFileURL.path else { throw OllamaError.invalidResponse }
            files.append(blob)
        }
        let bytes = try files.reduce(Int64(0)) { total, url in
            total + Int64(try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0)
        }
        return ModelTrashPlan(model: model, files: files, bytes: bytes)
    }

    static func trash(_ plan: ModelTrashPlan, client: OllamaClient) async throws {
        let fresh = try await self.plan(plan.model, client: client)
        guard Set(fresh.files) == Set(plan.files), fresh.bytes == plan.bytes else { throw OllamaError.invalidResponse }
        var ledger = restoreEntries()
        for url in fresh.files {
            var destination: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &destination)
            guard let trash = destination as URL? else { throw CocoaError(.fileWriteUnknown) }
            ledger.append(ModelRestoreEntry(original: url, trash: trash))
            save(ledger)
        }
    }

    static func restoreEntries() -> [ModelRestoreEntry] {
        UserDefaults.standard.data(forKey: ledgerKey).flatMap { try? JSONDecoder().decode([ModelRestoreEntry].self, from: $0) } ?? []
    }
    private static func save(_ entries: [ModelRestoreEntry]) {
        if let data = try? JSONEncoder().encode(entries) { UserDefaults.standard.set(data, forKey: ledgerKey) }
    }
    static func restore() throws {
        var entries = restoreEntries()
        for entry in entries.reversed() {
            guard entry.original.path.hasPrefix(root.standardizedFileURL.path + "/"),
                  !FileManager.default.fileExists(atPath: entry.original.path) else { throw CocoaError(.fileWriteFileExists) }
            try FileManager.default.moveItem(at: entry.trash, to: entry.original)
            entries.removeAll { $0.original == entry.original }
            save(entries)
        }
    }
}
