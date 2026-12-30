import SwiftUI
import AppKit

struct StorageReviewView: View {
    let ollama: OllamaClient
    @ObservedObject var screenshots: ScreenshotHistory
    @State private var confirmScreenshots = false
    @State private var showUninstaller = false
    @AppStorage("cleanupUnusedDays") private var unusedDays = 30
    @State private var scrollTarget = UUID()
    @State private var items: [CleanupItem] = []
    @State private var category: CleanupCategory?
    @State private var selected: Set<URL> = []
    @State private var scanning = false
    @State private var scanned = false
    @State private var scanDate: Date?
    @State private var available: Int64?
    @State private var capacity: Int?
    @State private var confirm = false
    @State private var advanced = false
    @State private var status = ""
    @State private var search = ""
    @State private var limit = 100
    @State private var pending: Set<URL> = []
    @State private var extensionFilter = "All types"
    @State private var sizeFilter = "Any size"
    @State private var ageFilter = "Any date"
    @State private var sortOrder = "Largest first"
    @State private var showReview = false
    @State private var scanTask: Task<Void, Never>?

    private var visible: [CleanupItem] {
        let cutoff: Double = ageFilter == "Older than 30 days" ? 30 : ageFilter == "Older than 90 days" ? 90 : 0
        let filtered = items.filter { item in
            let categoryMatches: Bool
            if category == .large {
                categoryMatches = item.bytes >= 200_000_000 && ![.apps, .caches, .installers].contains(item.category)
            } else { categoryMatches = category == nil || item.category == category }
            let sizeMatches = sizeFilter == "Any size"
                || (sizeFilter == "100 MB+" && item.bytes >= 100_000_000)
                || (sizeFilter == "1 GB+" && item.bytes >= 1_000_000_000)
            let ageMatches = cutoff == 0 || item.modified.map { Date().timeIntervalSince($0) >= cutoff * 86400 } == true
            let ext = item.url.pathExtension.lowercased()
            let typeMatches = extensionFilter == "All types" || (extensionFilter == "No extension" ? ext.isEmpty : extensionFilter == "." + ext)
            return categoryMatches && sizeMatches && ageMatches && typeMatches
                && (search.isEmpty || item.url.path.localizedCaseInsensitiveContains(search))
        }
        return filtered.sorted {
            if sortOrder == "Name" { return $0.url.lastPathComponent.localizedStandardCompare($1.url.lastPathComponent) == .orderedAscending }
            if sortOrder == "Oldest first" { return ($0.modified ?? .distantFuture) < ($1.modified ?? .distantFuture) }
            return $0.bytes > $1.bytes
        }
    }
    private var chosen: [CleanupItem] { items.filter { selected.contains($0.url) } }
    private func bytes(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
    private func total(_ list: [CleanupItem]) -> Int64 { list.reduce(0) { $0 + $1.bytes } }

    var body: some View {
        Group {
            if advanced {
                VStack(alignment: .leading, spacing: 0) {
                    HStack {
                        Button { advanced = false } label: { Label("Back to Mac Clear", systemImage: "chevron.left") }
                            .buttonStyle(PremiumButtonStyle())
                        Spacer()
                    }.padding(.horizontal, 18).padding(.top, 14)
                    StorageDetailsView(ollama: ollama, duplicateMode: true)
                }
            } else { overview }
        }.background { WorkspaceBackdrop() }
    }

    private var overview: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 800
            let columns = geo.size.width >= 800 ? 3 : 2
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("Mac Clear").font(.system(.title2, design: .rounded).bold())
                    if geo.size.width >= 650 {
                        HStack(alignment: .top, spacing: 14) {
                            hero.frame(maxWidth: .infinity)
                            diskCard.frame(width: 215)
                        }
                    } else {
                        hero
                        diskCard
                    }
                    HStack {
                        Label("Clean What You Don’t Need", systemImage: "sparkles").font(.system(.title3, design: .rounded).bold())
                        Spacer()
                        Button { showUninstaller = true } label: { Label("Uninstall apps", systemImage: "app.badge") }
                        Button("Duplicate tools") { advanced = true }.buttonStyle(PremiumButtonStyle())
                    }
                    if wide {
                        HStack(alignment: .top, spacing: 14) {
                            categoryGrid(columns: columns)
                            selectionCard.frame(width: 185)
                        }
                    } else {
                        categoryGrid(columns: columns)
                        selectionCard
                    }
                    if showReview {
                        reviewList.id("review")
                    } else {
                        if geo.size.width >= 690 {
                            HStack(alignment: .top, spacing: 14) {
                                previewPanel("Find Large Files", icon: "doc.richtext", items: largeItems, target: .large)
                                previewPanel("Old macOS Installers", icon: "arrow.clockwise", items: items.filter { $0.category == .installers }, target: .installers)
                            }
                        } else {
                            previewPanel("Find Large Files", icon: "doc.richtext", items: largeItems, target: .large)
                            previewPanel("Old macOS Installers", icon: "arrow.clockwise", items: items.filter { $0.category == .installers }, target: .installers)
                        }
                    }
                    HStack {
                        Label("Screenshot history", systemImage: "photo.stack")
                        Spacer()
                        Button("Clear all screenshots") { confirmScreenshots = true }
                            .disabled(screenshots.records.isEmpty)
                    }.padding(14).modifier(GlassCard(tint: .purple))
                    if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary) }
                }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
            }
            .onChange(of: scrollTarget) { _, _ in
                DispatchQueue.main.async { withAnimation { proxy.scrollTo("review", anchor: .top) } }
            }
            }
        }
        .background { WorkspaceBackdrop() }
        .onAppear { if !scanned && !scanning { scan() } }
        .onChange(of: category) { _, _ in extensionFilter = "All types" }
        .onChange(of: extensionFilter) { _, _ in limit = 100 }
        .onChange(of: unusedDays) { _, _ in if !scanning { scan() } }
        .sheet(isPresented: $showUninstaller) {
            AppUninstallSheet(close: { showUninstaller = false }, finished: { message in
                status = message
                items.removeAll { !FileManager.default.fileExists(atPath: $0.url.path) }
            })
        }
        .confirmationDialog("Delete all saved screenshots?", isPresented: $confirmScreenshots) {
            Button("Delete all screenshots", role: .destructive) { screenshots.clear() }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $confirm) {
            ActionConfirmationSheet(title: "Move \(chosen.count) items to Trash?",
                                    detail: "\(bytes(total(chosen))) selected. Review your selection before moving these items. You can restore them from Trash.",
                                    actionTitle: "Move to Trash",
                                    cancel: { confirm = false },
                                    action: { confirm = false; trash() })
        }
    }

    private var largeItems: [CleanupItem] {
        items.filter { $0.bytes >= 200_000_000 && ![.apps, .caches, .installers].contains($0.category) }
    }

    private func categoryGrid(columns: Int) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 10, alignment: .top), count: columns), spacing: 10) {
            ForEach(CleanupCategory.allCases.filter { $0 != .other }) { cat in
                let group = items.filter { $0.category == cat }
                Button {
                    openReview(cat)
                } label: {
                    VStack(alignment: .leading, spacing: 7) {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: cat.icon).font(.system(size: 21, weight: .semibold))
                                .foregroundStyle(.white).frame(width: 38, height: 38)
                                .background(LinearGradient(colors: [cat.tint.opacity(0.65), cat.tint], startPoint: .topLeading, endPoint: .bottomTrailing),
                                            in: RoundedRectangle(cornerRadius: 11))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(cat.rawValue).font(.subheadline.bold()).lineLimit(2)
                                Text(scanned ? bytes(total(group)) : "—").font(.headline)
                            }
                        }
                        Text(cat.detail).font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 2)
                        HStack {
                            Spacer()
                            Label("Review", systemImage: "chevron.right").font(.caption.bold()).foregroundStyle(.indigo)
                        }
                    }
                    .padding(12).frame(maxWidth: .infinity, minHeight: 135, maxHeight: .infinity, alignment: .leading)
                    .modifier(GlassCard(tint: cat.tint))
                    .contentShape(Rectangle())
                }.buttonStyle(SurfaceButtonStyle())
            }
        }.frame(maxWidth: .infinity)
    }

    private func openReview(_ cat: CleanupCategory?) {
        category = cat
        search = ""
        sizeFilter = "Any size"; ageFilter = "Any date"; sortOrder = "Largest first"
        limit = 100
        showReview = true
        scrollTarget = UUID()
    }

    private var selectionCard: some View {
        VStack(spacing: 11) {
            Image(systemName: "sparkles").font(.system(size: 28, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 58, height: 58)
                .background(LinearGradient(colors: [.purple, .blue], startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
            Text(bytes(total(chosen))).font(.system(.title2, design: .rounded).bold())
            Text("\(chosen.count) items selected").font(.caption).foregroundStyle(.secondary)
            Button("Clean selected") { confirm = true }
                .buttonStyle(PremiumButtonStyle(prominent: true)).tint(.indigo).disabled(chosen.isEmpty || scanning)
            Button("Review all items") { openReview(nil) }
                .buttonStyle(PremiumButtonStyle())
            Text("Items move to Trash after review.").font(.caption2).foregroundStyle(.secondary)
        }
        .padding(14).frame(maxWidth: .infinity)
        .background(LinearGradient(colors: [.indigo.opacity(0.13), .blue.opacity(0.07)], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(.indigo.opacity(0.16)))
    }

    private func previewPanel(_ title: String, icon: String, items list: [CleanupItem], target: CleanupCategory) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Label(title, systemImage: icon).font(.headline)
            if list.isEmpty {
                Text(scanning ? "Scanning…" : "No matching files found.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(list.prefix(4))) { item in
                HStack {
                Button {
                    if selected.contains(item.url) { selected.remove(item.url) }
                    else if CleanupScanner.canTrash(item) { selected.insert(item.url) }
                } label: {
                    HStack {
                        Image(systemName: item.category.icon).foregroundStyle(item.category.tint)
                        Text(item.url.lastPathComponent).lineLimit(1).font(.caption)
                        Spacer()
                        Text(bytes(item.bytes)).font(.caption).foregroundStyle(.secondary)
                        SelectionSwitch(selected: selected.contains(item.url))
                    }.padding(.vertical, 5).contentShape(Rectangle())
                }.buttonStyle(SurfaceButtonStyle()).disabled(pending.contains(item.url) || !CleanupScanner.canTrash(item))
                    .opacity(pending.contains(item.url) ? 0.4 : 1)
                Button { NSWorkspace.shared.activateFileViewerSelecting([item.url]) } label: {
                    Image(systemName: "folder")
                }.buttonStyle(.borderless).help("Open location in Finder")
                }
            }
            Button("View all") {
                openReview(target)
            }.buttonStyle(.borderless)
        }
        .padding(15).frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
    }

    private var hero: some View {
        HStack(spacing: 16) {
            Image(systemName: "sparkles")
                .font(.system(size: 29, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 60, height: 60)
                .background(LinearGradient(colors: [.purple, .blue], startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
            VStack(alignment: .leading, spacing: 5) {
                Text("Clean Your Mac").font(.system(size: 27, weight: .bold, design: .rounded))
                Text("Find space to reclaim, then review before cleaning.").font(.callout).foregroundStyle(.secondary)
                if let scanDate {
                    Text("Last scan · \(AnnouncementTime.display(scanDate))").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 4)
            if scanning {
                ProgressView().controlSize(.small)
                Button("Cancel") { scanTask?.cancel() }
            } else {
                Button("Scan now") { scan() }.buttonStyle(PremiumButtonStyle(prominent: true)).tint(.indigo)
            }
        }
        .padding(18).frame(minHeight: 130)
        .background {
            GeometryReader { geo in
                ZStack(alignment: .topTrailing) {
                    LinearGradient(colors: [.purple.opacity(0.28), .indigo.opacity(0.20), .cyan.opacity(0.23)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    RibbonShape().fill(LinearGradient(colors: [.indigo.opacity(0.05), .blue.opacity(0.23), .cyan.opacity(0.16)],
                                                      startPoint: .leading, endPoint: .trailing))
                        .frame(width: geo.size.width * 0.68, height: geo.size.height)
                }
            }.clipShape(RoundedRectangle(cornerRadius: 20))
        }
    }
    private var diskCard: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("Mac Storage", systemImage: "internaldrive").font(.headline)
            if let capacity, let available, capacity > 0 {
                let used = max(0, Int64(capacity) - available)
                HStack(spacing: 12) {
                    ZStack {
                        Circle().stroke(.secondary.opacity(0.16), lineWidth: 8)
                        Circle().trim(from: 0, to: min(1, Double(used) / Double(capacity)))
                            .stroke(LinearGradient(colors: [.blue, .indigo], startPoint: .top, endPoint: .bottom),
                                    style: StrokeStyle(lineWidth: 8, lineCap: .round)).rotationEffect(.degrees(-90))
                    }.frame(width: 48, height: 48)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("\(bytes(used)) used").font(.subheadline.bold())
                        Text("\(bytes(available)) available").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } else { Text("Storage unavailable").foregroundStyle(.secondary) }
        }.padding(15).frame(maxWidth: .infinity, alignment: .leading).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
    }
    private var reviewList: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(category?.rawValue ?? "Review all items", systemImage: "list.bullet.rectangle").font(.headline)
                Spacer()
                if category != nil { Button("All categories") { category = nil }.buttonStyle(PremiumButtonStyle()) }
                Button("Hide list") { showReview = false }.buttonStyle(PremiumButtonStyle())
                Button("Trash selected (\(chosen.count))") { confirm = true }
                    .buttonStyle(PremiumButtonStyle(prominent: true)).tint(.indigo).disabled(chosen.isEmpty || scanning)
            }
            if let category { Text(category.detail).font(.caption).foregroundStyle(.secondary) }
            if category == .apps {
                WorkspaceMenu(title: "Unused for", selection: $unusedDays, options: [14, 30, 60, 90, 180], display: { "\($0) days" })
                    .frame(maxWidth: 200)
                Text("Unknown usage means macOS has no last-use record; review these apps manually.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            ViewThatFits(in: .horizontal) {
                HStack { filters }
                VStack(alignment: .leading) { filters }
            }
            TextField("Search files by name or path", text: $search)
                .textFieldStyle(.plain).workspaceInput()
                .onChange(of: search) { _, _ in limit = 100 }
            if visible.isEmpty {
                Text(scanning ? "Scanning accessible folders…" : "No matching items found in accessible folders.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                ForEach(Array(visible.prefix(limit))) { item in
                    HStack(spacing: 10) {
                        Button {
                            if selected.contains(item.url) { selected.remove(item.url) }
                            else if CleanupScanner.canTrash(item) { selected.insert(item.url) }
                        } label: {
                            HStack(spacing: 10) {
                                SelectionSwitch(selected: selected.contains(item.url))
                                Image(systemName: item.category.icon).foregroundStyle(item.category.tint).frame(width: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.url.lastPathComponent).font(.subheadline.weight(.medium)).lineLimit(1)
                                    Text(item.url.deletingLastPathComponent().path).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                    if item.category == .apps {
                                        Text(item.usageKnown ? "Last used: \(item.modified?.formatted(date: .abbreviated, time: .omitted) ?? "Unknown")" : "Usage unknown · review")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Text(bytes(item.bytes)).font(.caption.monospacedDigit())
                            }
                            .padding(.vertical, 7).contentShape(Rectangle())
                        }.buttonStyle(SurfaceButtonStyle()).disabled(pending.contains(item.url) || !CleanupScanner.canTrash(item))
                    .opacity(pending.contains(item.url) ? 0.4 : 1)
                        Button { NSWorkspace.shared.activateFileViewerSelecting([item.url]) } label: {
                            Label("Finder", systemImage: "folder")
                        }.buttonStyle(.borderless).help("Open location in Finder")
                    }
                    Divider()
                }
                if visible.count > limit {
                    Button("Show more (\(limit) of \(visible.count))") { limit += 100 }
                        .buttonStyle(PremiumButtonStyle())
                }
            }
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
    }
    private var availableTypes: [String] {
        let relevant = items.filter { item in
            if category == .large { return item.bytes >= 200_000_000 && ![.apps, .caches, .installers].contains(item.category) }
            return category == nil || item.category == category
        }
        let extensions = Set(relevant.map { $0.url.pathExtension.lowercased() }.filter { !$0.isEmpty })
        return ["All types", "No extension"] + extensions.sorted().map { "." + $0 }
    }

    @ViewBuilder private var filters: some View {
        WorkspaceMenu(title: category.map { "\($0.rawValue) · file type" } ?? "All sections · file type", selection: $extensionFilter, options: availableTypes)
        WorkspaceMenu(title: "Size", selection: $sizeFilter, options: ["Any size", "100 MB+", "1 GB+"])
        WorkspaceMenu(title: "Date", selection: $ageFilter, options: ["Any date", "Older than 30 days", "Older than 90 days"])
        WorkspaceMenu(title: "Sort", selection: $sortOrder, options: ["Largest first", "Name", "Oldest first"])
    }

    private func scan() {
        guard !scanning else { return }
        scanning = true
        selected.removeAll()
        status = "Scanning accessible user folders and applications…"
        let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        available = values?.volumeAvailableCapacityForImportantUsage
        capacity = values?.volumeTotalCapacity
        scanTask = Task { @MainActor in
            let found = await CleanupScanner.scan(unusedDays: unusedDays) { partial in
                Task { @MainActor in
                    guard scanning else { return }
                    items = partial.sorted { $0.bytes > $1.bytes }
                    scanned = true
                    status = "Scanning… \(partial.count) items found"
                }
            }
            scanning = false
            if Task.isCancelled { status = "Scan cancelled."; return }
            items = found
            scanned = true
            scanDate = Date()
            status = "Scan complete · \(found.count) items. Protected folders may require macOS permission."
        }
    }
    private func trash() {
        let targets = chosen.filter { !pending.contains($0.url) }
        let eligible = targets.filter { CleanupScanner.canTrash($0) }
        let urls = Set(eligible.map(\.url))
        pending.formUnion(urls)
        selected.subtract(urls)
        status = "Moving \(urls.count) items to Trash…"
        Task { @MainActor in
            var moved = 0
            var failed = targets.count - eligible.count
            for item in eligible {
                let url = item.url
                if item.category == .apps && url.pathExtension.lowercased() == "app" {
                    status = await AppUninstaller.uninstall(url)
                    pending.remove(url)
                    if !FileManager.default.fileExists(atPath: url.path) { items.removeAll { $0.url == url }; moved += 1 }
                    else { failed += 1 }
                    continue
                }
                let success = await Task.detached(priority: .utility) {
                    do { try FileManager.default.trashItem(at: url, resultingItemURL: nil); return true }
                    catch { return false }
                }.value
                pending.remove(url)
                if success {
                    items.removeAll { $0.url == url }
                    moved += 1
                } else {
                    failed += 1
                }
            }
            status = "\(moved) moved to Trash; \(failed) could not be moved."
            let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
            available = values?.volumeAvailableCapacityForImportantUsage
            capacity = values?.volumeTotalCapacity
        }
    }
}
