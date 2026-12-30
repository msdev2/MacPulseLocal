import Foundation
import SwiftUI
import CoreServices
import AppKit

enum CleanupCategory: String, CaseIterable, Identifiable {
    case caches = "Cache files", apps = "Unused apps", large = "Large files", media = "Images & media"
    case archives = "ZIP, DMG & archives", installers = "Old macOS installers", other = "Other downloads"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .caches: "gauge.with.dots.needle.50percent"
        case .apps: "app.badge"
        case .large: "doc.richtext"
        case .media: "photo.on.rectangle"
        case .archives: "archivebox"
        case .installers: "arrow.triangle.2.circlepath"
        case .other: "folder"
        }
    }
    var tint: Color {
        switch self {
        case .caches: .purple
        case .apps: .blue
        case .large: .orange
        case .media: .teal
        case .archives: .indigo
        case .installers: .pink
        case .other: .cyan
        }
    }
    var detail: String {
        switch self {
        case .caches: "User app caches; apps may rebuild them."
        case .apps: "Apps not used within your selected period, plus apps with unknown usage."
        case .large: "Files of 200 MB or more."
        case .media: "Photos, videos and other media to review."
        case .archives: "Compressed files and disk images."
        case .installers: "Downloaded macOS installers, including in Applications."
        case .other: "Other files in Downloads."
        }
    }
}

struct CleanupItem: Identifiable {
    let url: URL
    let category: CleanupCategory
    let bytes: Int64
    let modified: Date?
    var usageKnown: Bool = true
    var id: URL { url }
}

enum CleanupScanner {
    static func scan(unusedDays: Int, onProgress: @escaping @Sendable ([CleanupItem]) -> Void) async -> [CleanupItem] {
        let worker = Task.detached(priority: .utility) { () -> [CleanupItem] in
            let fm = FileManager.default
            let home = fm.homeDirectoryForCurrentUser
            let keys: Set<URLResourceKey> = [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
            var result: [CleanupItem] = []
            for root in [URL(fileURLWithPath: "/Applications"), home.appending(path: "Applications")] {
                guard let children = try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys)) else { continue }
                for url in children where url.pathExtension.lowercased() == "app" {
                    if Task.isCancelled { return result }
                    guard let v = try? url.resourceValues(forKeys: keys), v.isSymbolicLink != true else { continue }
                    let installer = url.lastPathComponent.lowercased().hasPrefix("install macos")
                    var last: Date?
                    if let item = MDItemCreate(kCFAllocatorDefault, url.path as CFString) {
                        last = MDItemCopyAttribute(item, kMDItemLastUsedDate) as? Date
                    }
                    let old = last.map { Date().timeIntervalSince($0) >= Double(unusedDays) * 86400 } ?? true
                    guard installer || (old && !(Bundle(url: url)?.bundleIdentifier ?? "com.apple.").hasPrefix("com.apple.")) else { continue }
                    let size = StorageInventory.fastSize(at: url, deadline: Date().addingTimeInterval(4)).bytes
                    result.append(.init(url: url, category: installer ? .installers : .apps, bytes: size, modified: last, usageKnown: last != nil))
                    if result.count % 10 == 0 { onProgress(result) }
                }
            }
            onProgress(result)
            let caches = home.appending(path: "Library/Caches")
            if let children = try? fm.contentsOfDirectory(at: caches, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles]) {
                for url in children {
                    if Task.isCancelled { return result }
                    guard let v = try? url.resourceValues(forKeys: keys), v.isSymbolicLink != true else { continue }
                    let size = StorageInventory.fastSize(at: url, deadline: Date().addingTimeInterval(3)).bytes
                    if size > 0 { result.append(.init(url: url, category: .caches, bytes: size, modified: v.contentModificationDate)) }
                    if result.count % 15 == 0 { onProgress(result) }
                }
            }
            onProgress(result)
            let roots = ["Downloads", "Desktop", "Documents", "Movies", "Pictures"].map { home.appending(path: $0) }
            var seen = 0
            for root in roots {
                guard let entries = fm.enumerator(at: root, includingPropertiesForKeys: Array(keys),
                    options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { continue }
                while let url = entries.nextObject() as? URL {
                    if Task.isCancelled { return result }
                    seen += 1
                    if seen > 150_000 { return result.sorted { $0.bytes > $1.bytes } }
                    guard let v = try? url.resourceValues(forKeys: keys), v.isSymbolicLink != true,
                          v.isRegularFile == true, let bytes = v.fileSize, bytes > 0 else { continue }
                    let ext = url.pathExtension.lowercased()
                    let category: CleanupCategory
                    if url.lastPathComponent.lowercased().hasPrefix("install macos") && ["dmg", "pkg"].contains(ext) { category = .installers }
                    else if ["zip", "dmg", "pkg", "7z", "rar", "tar", "gz", "bz2", "xz"].contains(ext) { category = .archives }
                    else if ["jpg", "jpeg", "png", "heic", "webp", "gif", "tiff", "mov", "mp4", "m4v", "avi"].contains(ext) { category = .media }
                    else if bytes >= 200_000_000 { category = .large }
                    else if root.lastPathComponent == "Downloads" { category = .other }
                    else { continue }
                    result.append(.init(url: url, category: category, bytes: Int64(bytes), modified: v.contentModificationDate))
                    if result.count % 1000 == 0 { onProgress(result) }
                }
            }
            return result.sorted { $0.bytes > $1.bytes }
        }
        return await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
    }

    @MainActor static func canTrash(_ item: CleanupItem) -> Bool {
        let url = item.url.standardizedFileURL
        guard url.resolvingSymlinksInPath().path == url.path, FileManager.default.fileExists(atPath: url.path) else { return false }
        let home = FileManager.default.homeDirectoryForCurrentUser
        switch item.category {
        case .caches:
            return url.deletingLastPathComponent().path == home.appending(path: "Library/Caches").path
        case .apps, .installers:
            if item.category == .installers, ["dmg", "pkg"].contains(url.pathExtension.lowercased()) {
                return url.path.hasPrefix(home.appending(path: "Downloads").path + "/")
                    && url.lastPathComponent.lowercased().hasPrefix("install macos")
            }
            guard url.pathExtension.lowercased() == "app",
                  ["/Applications", home.appending(path: "Applications").path].contains(url.deletingLastPathComponent().path),
                  let id = Bundle(url: url)?.bundleIdentifier,
                  !NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == id }) else { return false }
            return item.category == .installers
                ? url.lastPathComponent.lowercased().hasPrefix("install macos")
                : !id.hasPrefix("com.apple.")
        default:
            let roots = ["Downloads", "Desktop", "Documents", "Movies", "Pictures"].map { home.appending(path: $0).path + "/" }
            return roots.contains { url.path.hasPrefix($0) }
        }
    }
}
