import SwiftUI
import Charts

struct DashboardView: View {
    @ObservedObject var environment: AppEnvironment
    let navigate: (String) -> Void
    @AppStorage("storageSummary") private var data: Data?
    @AppStorage("storageHistory") private var historyData: Data?
    @Environment(\.colorScheme) private var scheme
    @State private var search = ""
    @State private var available: Int64?
    @State private var capacity: Int?
    @State private var models: [OllamaModel]?
    @State private var checking = true

    private struct Mode: Identifiable {
        let id: String
        let title: String
        let detail: String
        let icon: String
        let tint: Color
    }
    private let modes: [Mode] = [
        .init(id: "storage", title: "Mac Clear", detail: "Storage, large files aur duplicates", icon: "trash", tint: .blue),
        .init(id: "screen", title: "Screen AI", detail: "Screen read, review aur regenerate", icon: "viewfinder", tint: .purple),
        .init(id: "clipper", title: "Clipper", detail: "Clipboard history aur pinned items", icon: "clipboard", tint: .pink),
        .init(id: "models", title: "Local AI", detail: "Ollama models manage karein", icon: "cube.transparent", tint: .indigo),
        .init(id: "reminders", title: "Reminders", detail: "Breaks aur voice reminders", icon: "bell.badge", tint: .orange),
        .init(id: "explain", title: "Explain", detail: "Guide, examples aur all features", icon: "book.pages", tint: .indigo),
        .init(id: "settings", title: "Mac Manage", detail: "Permissions, voice aur shortcuts", icon: "gearshape", tint: .teal)
    ]
    private var filtered: [Mode] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return query.isEmpty ? modes : modes.filter { ($0.title + " " + $0.detail).localizedCaseInsensitiveContains(query) }
    }
    private var summary: StorageSummary? { data.flatMap { try? JSONDecoder().decode(StorageSummary.self, from: $0) } }
    private var history: [StorageSummary] { historyData.flatMap { try? JSONDecoder().decode([StorageSummary].self, from: $0) } ?? [] }
    private var categories: [(key: String, value: Int64)] {
        (summary?.categories ?? [:]).filter { $0.value > 0 }.sorted { $0.value > $1.value }
    }
    private let palette: [Color] = [.indigo, .teal, .orange, .purple, .blue, .pink]

    var body: some View {
        GeometryReader { geometry in
            let width = geometry.size.width
            let inset: CGFloat = width >= 1100 ? 36 : 24
            let contentWidth = max(0, width - inset * 2)
            let columns = contentWidth >= 900 ? 5 : contentWidth >= 620 ? 3 : 2
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header(wide: contentWidth >= 760)
                    VStack(alignment: .leading, spacing: 14) {
                        HStack(alignment: .firstTextBaseline) {
                            Label("Choose a mode", systemImage: "sparkles")
                                .font(.system(.title2, design: .rounded).bold())
                            Spacer()
                            Text("\(modes.count) tools").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        }
                        if filtered.isEmpty {
                            Text("Koi matching mode nahi mila. Search clear karke dekhein.")
                                .foregroundStyle(.secondary).padding(.vertical, 18)
                        } else {
                            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 14, alignment: .top), count: columns), spacing: 14) {
                                ForEach(filtered) { mode in
                                    modeCard(mode)
                                }
                            }
                        }
                    }
                    HStack(alignment: .top, spacing: 14) {
                        if let last = environment.screenshots.records.first,
                           let image = environment.screenshots.image(last) {
                            VStack(alignment: .leading, spacing: 10) {
                                Label("Last screenshot", systemImage: "photo").font(.headline)
                                Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: 140)
                                Text(AnnouncementTime.display(last.date)).font(.caption).foregroundStyle(.secondary)
                                HStack {
                                    Button("Copy") {
                                        NSPasteboard.general.clearContents()
                                        NSPasteboard.general.writeObjects([image])
                                    }
                                    Button("Screen AI") { environment.sendToScreenAI(image) }
                                }
                            }.padding(14).modifier(GlassCard(tint: .purple))
                             .frame(maxWidth: 320)
                        }
                        DashboardClipsPanel(manager: environment.clipper)
                            .frame(maxWidth: .infinity)
                    }
                    if contentWidth >= 850 {
                        let gap: CGFloat = 16
                        let unit = (contentWidth - gap * 2) / 4.4
                        HStack(alignment: .top, spacing: gap) {
                            storagePanel.frame(width: unit * 2)
                            aiPanel.frame(width: unit * 1.2)
                            activityPanel.frame(width: unit * 1.2)
                        }
                    } else {
                        VStack(spacing: 14) {
                            storagePanel
                            aiPanel
                            activityPanel
                        }
                    }
                }
                .frame(width: contentWidth, alignment: .leading)
                .padding(.horizontal, inset).padding(.vertical, 24)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background {
            if scheme == .dark { Color(nsColor: .windowBackgroundColor).ignoresSafeArea() }
            else { WorkspaceBackdrop() }
        }
        .task { await refresh() }
    }

    private func modeCard(_ mode: Mode) -> some View {
        Button {
            search = ""
            navigate(mode.id)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top) {
                    Image(systemName: mode.icon)
                        .font(.system(size: 29, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 52, height: 52)
                        .background(
                            LinearGradient(colors: [mode.tint.opacity(0.72), mode.tint], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 16))
                        .shadow(color: mode.tint.opacity(0.23), radius: 7, y: 4)
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right")
                        .font(.caption.bold()).foregroundStyle(mode.tint)
                        .padding(8).background(.regularMaterial, in: Circle())
                }
                Spacer(minLength: 4)
                Text(mode.title).font(.system(.title3, design: .rounded).bold()).foregroundStyle(.primary)
                Text(mode.detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 155, maxHeight: .infinity, alignment: .leading)
            .modifier(GlassCard(tint: mode.tint))
            .contentShape(RoundedRectangle(cornerRadius: 20))
        }.buttonStyle(SurfaceButtonStyle())
    }

    private func header(wide: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if wide {
                HStack(alignment: .center, spacing: 14) {
                    greetingText
                    Spacer(minLength: 8)
                    searchField.frame(width: 240)
                    explainButton
                    chatButton
                }
            } else {
                HStack { greetingText; Spacer(); explainButton; chatButton }
                searchField
            }
        }
        .padding(20).frame(maxWidth: .infinity, alignment: .leading)
        .background {
            GeometryReader { geo in
                ZStack(alignment: .topTrailing) {
                    LinearGradient(colors: [.indigo.opacity(0.13), .purple.opacity(0.10), .blue.opacity(0.08)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                    WaveShape().fill(.indigo.opacity(0.12))
                        .frame(width: geo.size.width * 0.55, height: geo.size.height * 0.72)
                }
            }.clipShape(RoundedRectangle(cornerRadius: 22))
        }
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(.indigo.opacity(0.10)))
    }
    private var greetingText: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(greeting).font(.system(size: 32, weight: .bold, design: .rounded))
            Text("Keep your Mac clean, productive aur local AI se connected.")
                .foregroundStyle(.secondary).font(.callout)
        }
    }
    private var explainButton: some View {
        Button { navigate("explain") } label: {
            Label("Explain", systemImage: "book.pages").padding(.vertical, 4)
        }.buttonStyle(PremiumButtonStyle(prominent: false))
    }
    private var chatButton: some View {
        Button { environment.floatingPanel.showChat(environment: environment) } label: {
            Label("Open chat", systemImage: "sparkles").padding(.vertical, 4)
        }.buttonStyle(PremiumButtonStyle(prominent: true)).tint(.indigo)
    }
    private var searchField: some View {
        HStack {
            Image(systemName: "magnifyingglass").foregroundStyle(.indigo)
            TextField("Find a mode…", text: $search)
                .textFieldStyle(.plain).workspaceInput()
                .onSubmit {
                    if filtered.count == 1 { let id = filtered[0].id; search = ""; navigate(id) }
                }
            if !search.isEmpty {
                Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).pointerCursor()
            }
        }
        .padding(11).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.indigo.opacity(0.22)))
    }
    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        return hour < 12 ? "Good morning" : hour < 17 ? "Good afternoon" : "Good evening"
    }
    private func panel<Content: View>(_ title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon).font(.headline).foregroundStyle(.indigo)
            content()
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.indigo.opacity(0.12)))
    }
    private var storagePanel: some View {
        panel("Storage overview", icon: "internaldrive") {
            if let capacity, let available, capacity > 0 {
                let used = max(0, Int64(capacity) - available)
                ProgressView(value: Double(used), total: Double(capacity)).tint(.indigo)
                Text("\(size(used)) used · \(size(available)) available").font(.caption).foregroundStyle(.secondary)
            }
            if categories.isEmpty {
                Text("Storage scan ke baad category breakdown dikhega.").font(.callout).foregroundStyle(.secondary)
            } else {
                HStack {
                    Chart(Array(categories.enumerated()), id: \.element.key) { index, item in
                        SectorMark(angle: .value("Size", item.value), innerRadius: .ratio(0.65), angularInset: 1.5)
                            .foregroundStyle(palette[index % palette.count])
                    }.frame(width: 90, height: 90)
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(Array(categories.prefix(5).enumerated()), id: \.element.key) { index, item in
                            HStack {
                                Circle().fill(palette[index % palette.count]).frame(width: 8, height: 8)
                                Text(item.key)
                                Spacer()
                                Text(size(item.value)).foregroundStyle(.secondary)
                            }.font(.caption)
                        }
                    }
                }
            }
        }
    }
    private var aiPanel: some View {
        panel("Local AI status", icon: "cpu") {
            Text(checking ? "Checking…" : models == nil ? "Ollama offline" : "\(models?.count ?? 0) models available")
                .font(.callout).foregroundStyle(.secondary)
            ForEach(Array((models ?? []).prefix(4))) { model in
                HStack {
                    Circle().fill(model.name == environment.ollama.selectedModel ? Color.green : Color.gray.opacity(0.5))
                        .frame(width: 8, height: 8)
                    Text(model.name).font(.caption).lineLimit(1)
                }
            }
            Button("Refresh status") { Task { await refresh() } }.buttonStyle(PremiumButtonStyle())
        }
    }
    private var activityPanel: some View {
        panel("Recent scans", icon: "clock.arrow.circlepath") {
            if history.isEmpty {
                Text("Abhi koi scan history nahi hai.").font(.callout).foregroundStyle(.secondary)
            } else {
                ForEach(Array(history.prefix(4).enumerated()), id: \.offset) { _, entry in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(entry.date.formatted(date: .abbreviated, time: .omitted))
                        Text(AnnouncementTime.display(entry.date)).foregroundStyle(.secondary)
                    }.font(.caption)
                }
            }
        }
    }
    private func size(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }
    @MainActor private func refresh() async {
        let values = try? URL(fileURLWithPath: "/").resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey, .volumeTotalCapacityKey])
        available = values?.volumeAvailableCapacityForImportantUsage
        capacity = values?.volumeTotalCapacity
        checking = true
        models = try? await environment.ollama.models()
        checking = false
    }
}

private struct WaveShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 0, y: rect.height))
        path.addQuadCurve(to: CGPoint(x: rect.width * 0.55, y: rect.height * 0.25), control: CGPoint(x: rect.width * 0.2, y: rect.height))
        path.addQuadCurve(to: CGPoint(x: rect.width, y: rect.height * 0.65), control: CGPoint(x: rect.width * 0.72, y: -rect.height * 0.25))
        path.addLine(to: CGPoint(x: rect.width, y: rect.height))
        path.closeSubpath()
        return path
    }
}

private struct DashboardClipsPanel: View {
    @ObservedObject var manager: ClipboardManager
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Recent clips", systemImage: "clipboard").font(.headline)
                Spacer()
                Toggle("Enable Clipper", isOn: $manager.enabled).toggleStyle(.switch)
            }
            if manager.records.isEmpty {
                Text("Enable Clipper to keep recent copies.").font(.caption).foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 135), alignment: .leading)], alignment: .leading, spacing: 6) {
                    ForEach(Array(manager.records.prefix(10))) { record in
                        Button { manager.paste(record, into: nil) } label: {
                            HStack(spacing: 6) {
                                if let image = record.thumbnail {
                                    Image(nsImage: image).resizable().scaledToFit().frame(width: 24, height: 22)
                                } else { Image(systemName: record.pinned ? "pin.fill" : "doc.text").foregroundStyle(.indigo) }
                                Text(record.title).font(.caption).lineLimit(1)
                                Spacer(minLength: 0)
                                Image(systemName: "doc.on.doc").font(.caption2)
                            }.padding(7).background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                        }.buttonStyle(.plain).pointerCursor().help("Copy again")
                    }
                }
            }
        }.padding(14).modifier(GlassCard(tint: .pink))
    }
}
