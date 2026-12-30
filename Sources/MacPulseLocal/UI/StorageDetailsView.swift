import SwiftUI
import UniformTypeIdentifiers
import QuickLookThumbnailing

struct StorageDetailsView: View {
    let ollama: OllamaClient
    var duplicateMode = false
    @State private var picking = false
    @State private var pickingDev = false
    @State private var files: [ScanFile] = []
    @State private var busy = false
    @State private var message = "Scan ke liye ek folder select karein."
    @State private var task: Task<Void, Never>?
    @State private var duplicatesOnly = true
    @State private var selected: Set<URL> = []
    @State private var root: URL?
    @State private var scannedAt: Date?
    @State private var restored = false
    @State private var recentScans: [DuplicateScanCache] = []
    @State private var deleting: Set<URL> = []
    @State private var confirmTrash = false
    @State private var inventory: [InventoryItem] = InventoryCache.items ?? []
    @State private var hasScanned = InventoryCache.items != nil
    @State private var inventoryExpanded = true
    @State private var category = "All"
    @State private var fileType = "All types"
    @State private var fileCategory = "All"
    @State private var fileSize = "Any size"
    @State private var showAll = false
    @State private var inventoryBusy = false
    @State private var inventoryStatus = ""
    @State private var inventoryTask: Task<Void, Never>?
    @State private var ageThreshold = 30
    @State private var inventorySelection: Set<URL> = []
    @State private var confirmInventory = false
    @State private var suggestions: [URL: String] = [:]
    @State private var suggesting: Set<URL> = []
    @State private var excluded = Set(UserDefaults.standard.stringArray(forKey: "storageExcluded") ?? [])
    @State private var favorites = Set(UserDefaults.standard.stringArray(forKey: "storageFavorites") ?? [])
    @State private var manageExclusions = false
    @State private var gridWidth: CGFloat = 800

    private var displayed: [ScanFile] {
        files.filter { file in
            let categoryOK = !duplicateMode || fileCategory == "All" || fileKind(file.url) == fileCategory
            let sizeOK = !duplicateMode || fileSize == "Any size" ||
                (fileSize == "Under 1 MB" && file.bytes < 1_000_000) ||
                (fileSize == "1–100 MB" && file.bytes >= 1_000_000 && file.bytes <= 100_000_000) ||
                (fileSize == "Over 100 MB" && file.bytes > 100_000_000)
            return !isExcluded(file.url) && matchesType(file.url) && categoryOK && sizeOK && (!duplicatesOnly || file.duplicateGroup != nil)
        }
            .sorted { a, b in
                let af = favorites.contains(a.url.path), bf = favorites.contains(b.url.path)
                return af == bf ? a.bytes > b.bytes : af
            }
    }

    private var visibleSelection: Set<URL> {
        selected.intersection(Set(displayed.map(\.url)))
    }

    private let categories = ["Apps", "Caches", "Developer", "Downloads", "Ollama Models", "Project Bloat"]
    private var filteredInventory: [InventoryItem] {
        inventory.filter {
            !isExcluded($0.url) && matchesType($0.url) && (category == "All" || $0.category == category)
                && ($0.category != "Apps" || ($0.ageDays ?? 0) >= ageThreshold)
        }
    }

    private func fileKind(_ url: URL) -> String {
        let ext = url.pathExtension.lowercased()
        if ["jpg", "jpeg", "png", "heic", "gif", "webp", "tiff", "svg", "bmp", "raw"].contains(ext) { return "Images" }
        if ["mp4", "mov", "mkv", "avi", "webm", "m4v"].contains(ext) { return "Video" }
        if ["mp3", "wav", "m4a", "aac", "flac", "aiff"].contains(ext) { return "Audio" }
        if ["zip", "dmg", "rar", "7z", "gz", "tar", "pkg"].contains(ext) { return "Archives & DMG" }
        if ["pdf", "doc", "docx", "txt", "pages", "xlsx", "pptx", "csv"].contains(ext) { return "Documents" }
        return "Other"
    }

    private func matchesType(_ url: URL) -> Bool {
        fileType == "All types" || (fileType == "No extension" ? url.pathExtension.isEmpty : "." + url.pathExtension.lowercased() == fileType)
    }

    private var fileTypes: [String] {
        let urls = inventory.map(\.url) + files.map(\.url)
        let extensions = Set(urls.map { $0.pathExtension.lowercased() }.filter { !$0.isEmpty })
        return ["All types", "No extension"] + extensions.sorted().map { "." + $0 }
    }

    var body: some View {
        ScrollView {
        VStack(alignment: .leading, spacing: 18) {
            Text(duplicateMode ? "Duplicate files" : "Storage Cleaner").font(.system(.largeTitle, design: .rounded).bold())
            Text(duplicateMode ? "Identical files ko type aur size ke hisaab se review karein." : "Apps, caches, downloads aur large files ko review karein.")
                .foregroundStyle(.secondary)
            HStack {
                if !duplicateMode { Button("Refresh inventory") { scanInventory() }.disabled(inventoryBusy)
                if inventoryBusy {
                    ProgressView().controlSize(.small)
                    Button("Cancel scan") { inventoryTask?.cancel() }
                }
                }
                if !duplicateMode { Button("Select Dev Folder") { pickingDev = true; picking = true }.disabled(busy || inventoryBusy) }
                Button("Select folder") { pickingDev = false; picking = true }.disabled(busy)
                if duplicateMode, let root {
                    Button("Rescan") { scanFolder(root) }.disabled(busy)
                }
                if busy { ProgressView().controlSize(.small); Button("Cancel") { task?.cancel() } }
                Spacer()
                Button("Exclusions") { manageExclusions = true }
                Toggle("Duplicates only", isOn: $duplicatesOnly).toggleStyle(.switch)
                Button("Move Selected to Trash") { confirmTrash = true }.disabled(visibleSelection.isEmpty || busy || !deleting.isEmpty)
            }
            HStack(alignment: .top, spacing: 10) {
                WorkspaceMenu(title: "File type", selection: $fileType, options: fileTypes).frame(maxWidth: 220)
                if duplicateMode {
                    WorkspaceMenu(title: "Category", selection: $fileCategory, options: ["All", "Images", "Video", "Audio", "Archives & DMG", "Documents", "Other"])
                        .frame(maxWidth: 220)
                    WorkspaceMenu(title: "Size", selection: $fileSize, options: ["Any size", "Under 1 MB", "1–100 MB", "Over 100 MB"])
                        .frame(maxWidth: 180)
                }
            }
            if let root, duplicateMode {
                if recentScans.count > 1 {
                    WorkspaceMenu(title: "Recent locations", selection: Binding(
                        get: { root.path },
                        set: { path in
                            if let scan = recentScans.first(where: { $0.resolvedRoot().path == path || $0.root.path == path }) {
                                restore(scan)
                            }
                        }), options: recentScans.map { $0.resolvedRoot().path },
                        display: { URL(fileURLWithPath: $0).lastPathComponent + " · " + $0 })
                        .frame(maxWidth: 440).disabled(busy)
                }
                HStack {
                    Label(root.path, systemImage: "folder").lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if let scannedAt { Text("Last scan: " + scannedAt.formatted(date: .abbreviated, time: .shortened)) }
                }.font(.caption).foregroundStyle(.secondary)
            }
            Text(message).foregroundStyle(.secondary)
            if !duplicateMode {
            OllamaModelsView(client: ollama, compact: true)
            if inventoryBusy {
                Text(inventoryStatus.isEmpty ? "Storage inventory scan ho raha hai…" : inventoryStatus)
                    .foregroundStyle(.secondary)
            }
            if hasScanned || !inventory.isEmpty {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 125), spacing: 10)], spacing: 10) {
                    ForEach(categories.filter { $0 != "Project Bloat" || inventory.contains(where: { $0.category == "Project Bloat" }) }, id: \.self) { name in
                        let items = inventory.filter { $0.category == name && !isExcluded($0.url) }
                        Button {
                            category = category == name ? "All" : name
                            inventoryExpanded = true
                            showAll = false
                        } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(name).font(.subheadline.weight(.semibold))
                                Text(ByteCountFormatter.string(fromByteCount: items.reduce(0) { $0 + $1.bytes }, countStyle: .file))
                                    .font(.system(.title3, design: .rounded).bold())
                                Text("\(items.count) items").font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading).padding(12)
                            .background(category == name ? Color.accentColor.opacity(0.17) : Color.secondary.opacity(0.09),
                                        in: RoundedRectangle(cornerRadius: 12))
                        }.buttonStyle(.plain).pointerCursor()
                    }
                }
                DisclosureGroup("Apps, caches & developer inventory", isExpanded: $inventoryExpanded) {
                    HStack {
                        WorkspaceMenu(title: "Category", selection: $category, options: ["All"] + categories)
                            .frame(maxWidth: 220)
                        Spacer()
                        Button("Trash selected") { confirmInventory = true }.disabled(inventorySelection.isEmpty || !deleting.isEmpty)
                    }
                    WorkspaceMenu(title: "Unused apps", selection: $ageThreshold, options: [30, 60, 90], display: { "\($0)+ days" })
                        .frame(maxWidth: 200)
                    if filteredInventory.isEmpty {
                        Text("Is category mein matching items nahi mile. Permissions aur filters check karein.")
                            .foregroundStyle(.secondary).padding(.vertical, 8)
                    }
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(Array(filteredInventory.prefix(showAll ? Int.max : 30))) { item in
                                VStack(alignment: .leading, spacing: 4) {
                                HStack {
                                    if canTrash(item) {
                                        Toggle("", isOn: Binding(get: { inventorySelection.contains(item.url) }, set: {
                                            if $0 { inventorySelection.insert(item.url) } else { inventorySelection.remove(item.url) }
                                        })).labelsHidden()
                                    }
                                    Image(nsImage: NSWorkspace.shared.icon(forFile: item.url.path))
                                        .resizable().scaledToFit().frame(width: 26, height: 26)
                                    Text(item.url.lastPathComponent)
                                    Text(item.category).foregroundStyle(.secondary)
                                    Spacer()
                                    if let days = item.ageDays { Text("\(days)d\(item.estimated ? " est." : "")").font(.caption) }
                                    Text(ByteCountFormatter.string(fromByteCount: item.bytes, countStyle: .file))
                                    Button { NSWorkspace.shared.activateFileViewerSelecting([item.url]) } label: {
                                        Image(systemName: "folder")
                                    }.buttonStyle(.borderless).help("Show in Finder")
                                }
                                Text(inventoryReason(item)).font(.caption).foregroundStyle(.secondary)
                                if let suggestion = suggestions[item.url] {
                                    Text(suggestion).font(.caption).foregroundStyle(.secondary)
                                } else {
                                    Button("Explain with local AI") {
                                        explain(url: item.url, bytes: item.bytes, age: item.ageDays, category: item.category)
                                    }.font(.caption).disabled(suggesting.contains(item.url))
                                }
                                }
                                .opacity(deleting.contains(item.url) ? 0.4 : 1)
                                .disabled(deleting.contains(item.url))
                                .help(item.url.path)
                                .contextMenu { Button("Exclude from scans") { exclude(item.url) } }
                            }
                        }
                    if filteredInventory.count > 30 {
                        Button(showAll ? "Show less" : "Show all \(filteredInventory.count) items") { showAll.toggle() }
                    }
                    Text("Apps aur caches ko move karne se pehle details check karein. Ollama model files protected hain.").font(.caption)
                }
            }
            }
            if !files.isEmpty {
                ChartBar(files: files)
            }
            if !displayed.isEmpty {
            Text(duplicateMode ? "Verified duplicates" : "Large files & duplicates").font(.system(.title2, design: .rounded).bold())
            LazyVStack(alignment: .leading, spacing: 12) {
            if duplicateMode && duplicatesOnly {
                let groups = Dictionary(grouping: displayed, by: { $0.duplicateGroup ?? $0.url.path })
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: gridWidth >= 950 ? 2 : 1), alignment: .leading, spacing: 12) {
                ForEach(groups.keys.sorted { (groups[$0]?.first?.bytes ?? 0) > (groups[$1]?.first?.bytes ?? 0) }, id: \.self) { key in
                    if let copies = groups[key], let first = copies.first {
                        VStack(alignment: .leading, spacing: 12) {
                            HStack {
                                Image(systemName: "doc.on.doc").foregroundStyle(.indigo)
                                Text(first.url.lastPathComponent).font(.headline).lineLimit(1)
                                Spacer()
                                Text("\(copies.count) copies").foregroundStyle(.secondary)
                                Text(ByteCountFormatter.string(fromByteCount: first.bytes, countStyle: .file))
                            }
                            let ordered = copies.sorted { $0.url.path < $1.url.path }
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: duplicateColumns), alignment: .leading, spacing: 10) {
                                ForEach(ordered) { file in
                                    duplicateTile(file, group: ordered)
                                }
                            }
                        }.padding(12).modifier(GlassCard(tint: .indigo))
                    }
                }
                }
            } else {
                ForEach(displayed) { file in fileRow(file) }
            }
            }
            }
        }
        .padding(28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
        }
        .onAppear {
            restoreDuplicateScan()
            if !duplicateMode && !hasScanned && !inventoryBusy { scanInventory() }
        }
        .sheet(isPresented: $manageExclusions) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Scan exclusions").font(.system(.title2, design: .rounded).bold())
                Text("Excluded files aur folders scan mein skip honge.").foregroundStyle(.secondary)
                if excluded.isEmpty { Text("Abhi koi exclusion nahi hai.") }
                List(excluded.sorted(), id: \.self) { path in
                    HStack {
                        Text(path).textSelection(.enabled)
                        Spacer()
                        Button("Remove") {
                            excluded.remove(path)
                            UserDefaults.standard.set(Array(excluded), forKey: "storageExcluded")
                        }
                    }
                }.frame(minHeight: 120)
                Button("Done") { manageExclusions = false }
            }.padding(20).frame(width: 460)
        }
        .sheet(isPresented: $confirmInventory) {
            reviewSheet(
                inventory.filter { inventorySelection.contains($0.url) }.map { ($0.url, $0.bytes, inventoryReason($0)) },
                close: { confirmInventory = false },
                move: { confirmInventory = false; moveInventory() }
            )
        }
        .sheet(isPresented: $confirmTrash) {
            reviewSheet(
                files.filter { visibleSelection.contains($0.url) }.map { ($0.url, $0.bytes, $0.duplicateGroup == nil ? "Review · Large file; check before moving." : "Review · Identical copy found.") },
                close: { confirmTrash = false },
                move: { confirmTrash = false; moveSelected() }
            )
        }
        .fileImporter(isPresented: $picking, allowedContentTypes: [.folder]) { result in
            guard case .success(let root) = result else { return }
            if pickingDev {
                inventoryBusy = true
                Task { @MainActor in
                    let access = root.startAccessingSecurityScopedResource()
                    defer { if access { root.stopAccessingSecurityScopedResource() }; inventoryBusy = false }
                    let project = await StorageInventory.projectBloat(in: root, excluded: excluded)
                    inventory.removeAll { $0.category == "Project Bloat" }
                    inventory += project
                    category = "Project Bloat"
                    inventorySelection.removeAll()
                    message = "30+ days project folders: \(project.count)"
                }
                return
            }
            scanFolder(root)
        }
    }

    private var duplicateColumns: Int {
        let groupWidth = gridWidth >= 950 ? (gridWidth - 12) / 2 : gridWidth
        return groupWidth >= 360 ? 2 : 1
    }

    private func duplicateTile(_ file: ScanFile, group: [ScanFile]) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            DuplicateFilePreview(url: file.url, root: root)
                .frame(height: 100)
            Text(file.url.lastPathComponent).font(.subheadline.weight(.semibold))
                .lineLimit(2).help(file.url.lastPathComponent)
            Text(file.url.deletingLastPathComponent().path)
                .font(.caption).foregroundStyle(.secondary).lineLimit(3)
                .truncationMode(.middle).help(file.url.path)
            Spacer(minLength: 0)
            Toggle(isOn: Binding(get: { !selected.contains(file.url) }, set: { keep in
                if keep { selected.remove(file.url) }
                else if group.contains(where: { $0.url != file.url && !selected.contains($0.url) }) { selected.insert(file.url) }
            })) {
                Text("Keep copy").font(.caption.weight(.medium))
            }.toggleStyle(.switch)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
                .font(.caption).buttonStyle(.plain).pointerCursor()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected.contains(file.url) ? Color.indigo.opacity(0.55) : Color.secondary.opacity(0.18), lineWidth: 1))
        .opacity(deleting.contains(file.url) ? 0.4 : 1)
        .disabled(deleting.contains(file.url))
    }

    private func selectDuplicateCopies() {
        guard duplicateMode else { return }
        let groups = Dictionary(grouping: files.filter { $0.duplicateGroup != nil }, by: { $0.duplicateGroup! })
        selected = Set(groups.values.flatMap { group in
            group.sorted { $0.url.path < $1.url.path }.dropFirst().map(\.url)
        })
    }

    private func fileRow(_ file: ScanFile) -> some View {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Toggle("", isOn: Binding(get: { selected.contains(file.url) }, set: { checked in
                            if checked { selected.insert(file.url) } else { selected.remove(file.url) }
                        })).labelsHidden()
                        Text(file.url.lastPathComponent).font(.headline)
                        Spacer()
                        Text(ByteCountFormatter.string(fromByteCount: file.bytes, countStyle: .file))
                        if file.duplicateGroup != nil { Text("Duplicate").foregroundStyle(.orange) }
                        Button { NSWorkspace.shared.activateFileViewerSelecting([file.url]) } label: {
                            Image(systemName: "folder")
                        }.buttonStyle(.borderless).help("Show in Finder")
                    }
                    Text(file.url.path).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    if let suggestion = suggestions[file.url] {
                        Text(suggestion).font(.caption).foregroundStyle(.secondary)
                    } else {
                        Button("Explain with local AI") { explain(file) }.font(.caption).disabled(suggesting.contains(file.url))
                    }
                }
                .opacity(deleting.contains(file.url) ? 0.4 : 1)
                .disabled(deleting.contains(file.url))
                .contextMenu {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
                    Button(favorites.contains(file.url.path) ? "Unpin" : "Pin to top") {
                        if favorites.contains(file.url.path) { favorites.remove(file.url.path) } else { favorites.insert(file.url.path) }
                        UserDefaults.standard.set(Array(favorites), forKey: "storageFavorites")
                    }
                    Button("Exclude from scans") { exclude(file.url) }
                }
    }

    private func restoreDuplicateScan() {
        guard duplicateMode, !restored else { return }
        restored = true
        recentScans = DuplicateScanCache.loadAll()
        guard let cache = recentScans.first else { return }
        restore(cache)
    }

    private func restore(_ cache: DuplicateScanCache) {
        root = cache.resolvedRoot()
        files = cache.files
        scannedAt = cache.date
        selected.removeAll()
        selectDuplicateCopies()
        suggestions.removeAll()
        message = "Last scan results loaded. Folder change hua ho to Rescan karein."
    }

    private func scanFolder(_ root: URL) {
        guard !busy else { return }
        self.root = root
        selected.removeAll()
        suggestions.removeAll()
        busy = true
        message = "Files scan aur duplicate verification chal rahi hai…"
        task = Task { @MainActor in
            defer { busy = false }
            let access = root.startAccessingSecurityScopedResource()
            defer { if access { root.stopAccessingSecurityScopedResource() } }
            do {
                guard !isExcluded(root) else { message = "Ye folder excluded hai."; return }
                let result = try await StorageScanner.scan(root: root, minimum: 200_000_000, excluded: excluded)
                files = result
                selectDuplicateCopies()
                scannedAt = Date()
                if duplicateMode {
                    DuplicateScanCache.save(root: root, files: result)
                    recentScans = DuplicateScanCache.loadAll()
                }
                StorageSummary.save(files: result)
                message = "Scan complete: \(result.count) files mili."
            } catch { message = "Scan stop hua ya folder access nahi mila." }
        }
    }

    private func scanInventory() {
        guard !inventoryBusy else { return }
        inventoryBusy = true
        inventoryStatus = "Storage inventory scan ho raha hai…"
        inventoryTask?.cancel()
        let currentExcluded = excluded
        inventoryTask = Task { @MainActor in
            let items = await StorageInventory.scan(excluded: currentExcluded) { activeCategory, partial in
                Task { @MainActor in
                    guard inventoryBusy else { return }
                    inventoryStatus = "Scanning \(activeCategory)… (\(partial.count) items found)"
                    if !partial.isEmpty {
                        inventory = partial
                        hasScanned = true
                    }
                }
            }
            InventoryCache.items = items
            inventory = items
            hasScanned = true
            inventoryBusy = false
            inventoryStatus = ""
            inventoryTask = nil
            category = "All"
            if Task.isCancelled {
                message = "Inventory scan cancel hua (\(items.count) items mile)."
            } else {
                StorageSummary.save(inventory: items)
            }
        }
    }

    private func canTrash(_ item: InventoryItem) -> Bool {
        guard !isExcluded(item.url), !excluded.contains(where: { $0.hasPrefix(item.url.standardizedFileURL.path + "/") }),
              item.category != "Ollama Models",
              item.url.resolvingSymlinksInPath().path == item.url.standardizedFileURL.path else { return false }
        if item.category == "Apps" {
            guard (item.ageDays ?? 0) >= ageThreshold,
                  let id = Bundle(url: item.url)?.bundleIdentifier else { return false }
            if NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == id }) { return false }
            return !id.hasPrefix("com.apple.")
        }
        if item.category == "Developer" {
            let parent = item.url.deletingLastPathComponent().lastPathComponent
            return ["DerivedData", "caches", "_cacache"].contains(item.url.lastPathComponent)
                || ["DerivedData", ".cache"].contains(parent)
        }
        return ["Caches", "Developer", "Downloads", "Project Bloat"].contains(item.category)
    }

    private func inventoryReason(_ item: InventoryItem) -> String {
        switch item.category {
        case "Apps": return "Review · App ka last use check karein; move karne par app remove hogi."
        case "Ollama Models": return "Keep · Model management ke liye Ollama section use karein."
        case "Caches", "Developer": return "Review · Cache ya build data dobara download ya rebuild ho sakta hai."
        case "Project Bloat": return "Review · Project dependencies dobara install karni pad sakti hain."
        default: return "Review · Download ki zaroorat check karein."
        }
    }

    private func reviewSheet(_ items: [(URL, Int64, String)], close: @escaping () -> Void, move: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Review before moving").font(.system(.title2, design: .rounded).bold())
            Text("Selected items: \(items.count) · \(ByteCountFormatter.string(fromByteCount: items.reduce(0) { $0 + $1.1 }, countStyle: .file))")
                .foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(items, id: \.0) { item in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(item.0.lastPathComponent).font(.headline)
                            Text(item.0.path).font(.caption).textSelection(.enabled)
                            Text(suggestions[item.0] ?? item.2).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 300)
            Text("Duplicate group mein kam se kam ek copy rakhi jayegi.").font(.caption)
            HStack {
                Spacer()
                Button("Cancel", action: close).buttonStyle(PremiumButtonStyle())
                Button("Move to Trash", role: .destructive, action: move)
                    .buttonStyle(PremiumButtonStyle(prominent: true))
            }
        }.padding(22).frame(width: 500)
    }

    private func isExcluded(_ url: URL) -> Bool {
        let path = url.standardizedFileURL.path
        return excluded.contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    private func exclude(_ url: URL) {
        excluded.insert(url.standardizedFileURL.path)
        UserDefaults.standard.set(Array(excluded), forKey: "storageExcluded")
        selected = selected.filter { !isExcluded($0) }
        inventorySelection = inventorySelection.filter { !isExcluded($0) }
    }

    private func moveInventory() {
        let items = inventory.filter { inventorySelection.contains($0.url) && canTrash($0) }
        deleting.formUnion(items.map(\.url))
        Task { @MainActor in
            var moved: Set<URL> = []
            for item in items {
                let url = item.url
                let success: Bool
                if item.category == "Apps" && url.pathExtension.lowercased() == "app" {
                    _ = await AppUninstaller.uninstall(url)
                    success = !FileManager.default.fileExists(atPath: url.path)
                } else {
                    success = await Task.detached(priority: .utility) {
                        do { try FileManager.default.trashItem(at: url, resultingItemURL: nil); return true }
                        catch { return false }
                    }.value
                }
                if success {
                    moved.insert(url)
                    inventory.removeAll { $0.url == url }
                    inventorySelection.remove(url)
                }
                deleting.remove(url)
            }
            InventoryCache.items = inventory.filter { $0.category != "Project Bloat" }
            message = "\(moved.count) items Trash mein move hui. \(inventorySelection.count) move nahi hui."
        }
    }

    private func explain(_ file: ScanFile) {
        explain(url: file.url, bytes: file.bytes, age: nil, category: file.url.pathExtension)
    }

    private func explain(url: URL, bytes: Int64, age: Int?, category: String) {
        suggesting.insert(url)
        Task { @MainActor in
            defer { suggesting.remove(url) }
            let days = age ?? (try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                .map { max(0, Int(Date().timeIntervalSince($0) / 86400)) }
            let prompt = """
            Assess this file using metadata only. Return JSON {"risk":"Safe|Review|Keep","reason":"one short Hinglish sentence"}.
            If uncertain choose Review. Name: \(url.lastPathComponent), category: \(category), extension: \(url.pathExtension), bytes: \(bytes), age days: \(days.map(String.init) ?? "unknown").
            """
            do {
                let raw = try await ollama.generate(prompt: prompt)
                let value = try JSONDecoder().decode(Suggestion.self, from: Data(raw.utf8))
                let risk = ["Safe", "Review", "Keep"].contains(value.risk) ? value.risk : "Review"
                suggestions[url] = "\(risk) · \(value.reason)"
            } catch { suggestions[url] = "Review · Local AI explanation available nahi hai." }
        }
    }

    private struct Suggestion: Decodable { let risk: String; let reason: String }

    private func moveSelected() {
        guard let root else { return }
        let access = root.startAccessingSecurityScopedResource()
        let selection = visibleSelection
        let urls = files.filter { file in
            guard selection.contains(file.url) else { return false }
            let path = file.url.standardizedFileURL.path
            let protected = ["/System/", "/Library/", "/usr/", "/bin/", "/sbin/", "/private/", "/Applications/"]
            guard !isExcluded(file.url), !protected.contains(where: { path.hasPrefix($0) }),
                  file.url.resolvingSymlinksInPath().path == path,
                  path.hasPrefix(root.standardizedFileURL.path + "/"),
                  let values = try? file.url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true, Int64(values.fileSize ?? -1) == file.bytes else { return false }
            return true
        }.map(\.url)
        let snapshot = files
        deleting.formUnion(urls)
        Task { @MainActor in
            defer { if access { root.stopAccessingSecurityScopedResource() } }
            let verified = await Task.detached(priority: .utility) {
                var allowed = Set<URL>()
                let groups = Dictionary(grouping: snapshot.filter { $0.duplicateGroup != nil }, by: { $0.duplicateGroup! })
                for (hash, group) in groups where group.contains(where: { selection.contains($0.url) }) {
                    let ordered = group.sorted {
                        if selection.contains($0.url) != selection.contains($1.url) { return !selection.contains($0.url) }
                        return $0.url.path < $1.url.path
                    }
                    let valid = ordered.filter { StorageScanner.fingerprint($0.url) == hash }
                    // Keep at least one currently verified copy, even if all were selected.
                    for file in valid.dropFirst() where selection.contains(file.url) { allowed.insert(file.url) }
                }
                for file in snapshot where file.duplicateGroup == nil && selection.contains(file.url) { allowed.insert(file.url) }
                return allowed
            }.value
            var moved = 0
            for url in urls {
                guard verified.contains(url) else { deleting.remove(url); continue }
                let success = await Task.detached(priority: .utility) {
                    do { try FileManager.default.trashItem(at: url, resultingItemURL: nil); return true }
                    catch { return false }
                }.value
                if success {
                    moved += 1
                    files.removeAll { $0.url == url }
                    selected.remove(url)
                }
                deleting.remove(url)
            }
            if duplicateMode {
                DuplicateScanCache.save(root: root, files: files)
                recentScans = DuplicateScanCache.loadAll()
            }
            message = "\(moved) files Trash mein move hui. \(selected.count) selected files move nahi hui."
        }
    }
}

private struct DuplicateFilePreview: View {
    let url: URL
    let root: URL?
    @State private var thumbnail: NSImage?

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9).fill(Color.secondary.opacity(0.09))
            Image(nsImage: thumbnail ?? NSWorkspace.shared.icon(forFile: url.path))
                .resizable().scaledToFit().padding(thumbnail == nil ? 22 : 5)
        }
        .task(id: url) {
            let access = root?.startAccessingSecurityScopedResource() ?? false
            defer { if access { root?.stopAccessingSecurityScopedResource() } }
            let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: 360, height: 220), scale: 2, representationTypes: .thumbnail)
            let image: NSImage? = await withCheckedContinuation { continuation in
                QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { representation, _ in
                    continuation.resume(returning: representation?.nsImage)
                }
            }
            if !Task.isCancelled { thumbnail = image }
        }
    }
}

private struct ChartBar: View {
    let files: [ScanFile]
    var body: some View {
        let total = max(1, files.reduce(Int64(0)) { $0 + $1.bytes })
        let duplicate = files.filter { $0.duplicateGroup != nil }.reduce(Int64(0)) { $0 + $1.bytes }
        GeometryReader { geo in
            HStack(spacing: 0) {
                Color.orange.frame(width: geo.size.width * CGFloat(duplicate) / CGFloat(total))
                Color.accentColor
            }.clipShape(Capsule())
        }
        .frame(height: 12)
        .accessibilityLabel("Listed file sizes, orange indicates duplicate groups")
    }
}
