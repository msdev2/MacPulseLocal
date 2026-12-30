import SwiftUI

struct OllamaModelsView: View {
    let client: OllamaClient
    var compact = false
    @AppStorage("intentModel") private var intentModel = "qwen2.5:1.5b"
    @AppStorage("visionModel") private var visionModel = "qwen2.5vl:7b"
    @State private var models: [OllamaModel] = []
    @State private var loaded: Set<String> = []
    @State private var selected = ""
    @State private var plan: ModelTrashPlan?
    @State private var confirm = false
    @State private var busy = false
    @State private var pending: String?
    @State private var expanded = true
    @State private var message = ""
    @State private var search = ""
    @State private var hasRestore = !OllamaModelManager.restoreEntries().isEmpty

    private var filtered: [OllamaModel] {
        models.filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) }
            .sorted { a, b in
                if (a.name == selected) != (b.name == selected) { return a.name == selected }
                return a.name.localizedStandardCompare(b.name) == .orderedAscending
            }
    }

    var body: some View {
        Group {
            if compact {
                DisclosureGroup("Ollama models", isExpanded: $expanded) { content }
            } else { content }
        }
        .task { await refresh() }
        .sheet(isPresented: $confirm) {
            if let plan {
                ActionConfirmationSheet(title: "Move model files to Trash?",
                    detail: "\(plan.model.name) · \(ByteCountFormatter.string(fromByteCount: plan.bytes, countStyle: .file)). Shared files will be preserved. Agar ye model commands ya Screen AI ke liye set hai, Mac Manage mein doosra model select karein.",
                    actionTitle: "Move to Trash", cancel: { confirm = false },
                    action: { confirm = false; remove(plan) })
            }
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 18) {
            if !compact {
                HStack(alignment: .center, spacing: 16) {
                    Image(systemName: "cube.transparent")
                        .font(.system(size: 34, weight: .semibold)).foregroundStyle(.white)
                        .frame(width: 66, height: 66)
                        .background(LinearGradient(colors: [.purple, .indigo, .blue], startPoint: .topLeading, endPoint: .bottomTrailing),
                                    in: RoundedRectangle(cornerRadius: 20))
                    VStack(alignment: .leading, spacing: 5) {
                        Text("Model library").font(.system(.title, design: .rounded).bold())
                        Text("Local models ka size, capabilities aur usage ek jagah.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(18).frame(maxWidth: .infinity, alignment: .leading)
                .modifier(GlassCard(tint: .purple))
                HStack {
                    metric("Models", value: "\(models.count)", icon: "cube.box")
                    metric("Disk size", value: size(models.compactMap(\.size).reduce(0, +)), icon: "internaldrive")
                    metric("Loaded", value: "\(loaded.count)", icon: "bolt.circle")
                }
            }
            HStack {
                if !compact {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search models", text: $search).textFieldStyle(.plain).workspaceInput()
                }
                Spacer(minLength: 0)
                Button { Task { await refresh() } } label: { Label("Refresh", systemImage: "arrow.clockwise") }
                    .disabled(busy || pending != nil)
                Button {
                    do { try OllamaModelManager.restore(); message = "Model files restore ho gayi."; Task { await refresh() } }
                    catch { message = error.localizedDescription }
                } label: { Label("Restore", systemImage: "arrow.uturn.backward") }
                    .disabled(!hasRestore || busy || pending != nil)
                if busy { ProgressView().controlSize(.small) }
            }
            if !message.isEmpty { Text(message).font(.callout).foregroundStyle(.secondary) }
            if filtered.isEmpty && !busy {
                Text(models.isEmpty ? "Koi local model available nahi hai. Ollama connection check karein." : "Matching model nahi mila.")
                    .foregroundStyle(.secondary)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: compact ? 240 : 270), spacing: 14, alignment: .top)], spacing: 14) {
                ForEach(filtered) { model in
                    ModelLibraryCard(model: model, client: client, selected: model.name == selected,
                                     loaded: loaded.contains(model.name), roles: roles(model.name),
                                     working: pending == model.name,
                                     select: {
                                         client.selectModel(model.name)
                                         selected = model.name
                                         message = "Default chat model selected."
                                     },
                                     unload: { unload(model) }, remove: { review(model) })
                        .disabled(busy || pending != nil)
                }
            }
        }
    }

    private func metric(_ title: String, value: String, icon: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: icon).font(.caption.weight(.semibold)).foregroundStyle(.indigo)
            Text(value).font(.system(.title2, design: .rounded).bold())
        }.frame(maxWidth: .infinity, alignment: .leading).padding(14).modifier(GlassCard())
    }
    private func size(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
    private func roles(_ name: String) -> [String] {
        var result: [String] = []
        if name == selected { result.append("Chat") }
        if name == intentModel { result.append("Commands") }
        if name == visionModel { result.append("Screen AI") }
        return result
    }
    @MainActor private func refresh() async {
        busy = true
        defer { busy = false }
        selected = client.selectedModel ?? ""
        do {
            models = try await client.models()
            loaded = (try? await client.loadedModels()) ?? []
            message = ""
        } catch { message = error.localizedDescription }
    }
    private func remove(_ plan: ModelTrashPlan) {
        pending = plan.model.name
        Task { @MainActor in
            defer { pending = nil; hasRestore = !OllamaModelManager.restoreEntries().isEmpty }
            do {
                try await OllamaModelManager.trash(plan, client: client)
                models.removeAll { $0.name == plan.model.name }
                if selected == plan.model.name { client.selectModel(""); selected = "" }
                message = "Model Trash mein move hua."
            } catch { message = error.localizedDescription }
        }
    }
    private func review(_ model: OllamaModel) {
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do { plan = try await OllamaModelManager.plan(model, client: client); confirm = true }
            catch { message = error.localizedDescription }
        }
    }
    private func unload(_ model: OllamaModel) {
        pending = model.name
        Task { @MainActor in
            defer { pending = nil }
            do {
                try await client.unload(model.name)
                loaded = try await client.loadedModels()
                message = "Model memory se unload hua."
            } catch { message = error.localizedDescription }
        }
    }
}

private struct ModelLibraryCard: View {
    let model: OllamaModel
    let client: OllamaClient
    let selected: Bool
    let loaded: Bool
    let roles: [String]
    let working: Bool
    let select: () -> Void
    let unload: () -> Void
    let remove: () -> Void
    @State private var info: OllamaModelInfo?

    private func usageGuide(_ capabilities: [String]) -> String {
        let uses = capabilities.compactMap { capability -> String? in
            switch capability.lowercased() {
            case "completion": return "chat aur text"
            case "vision": return "images aur screen analysis"
            case "tools": return "tool calls"
            case "embedding": return "search aur embeddings"
            case "thinking": return "reasoning"
            default: return nil
            }
        }
        return uses.isEmpty ? "Ollama capabilities: " + capabilities.joined(separator: ", ") : "Suitable for: " + uses.joined(separator: ", ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top) {
                Image(systemName: "cube.transparent")
                    .font(.system(size: 24, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(LinearGradient(colors: [.purple, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 13))
                Spacer()
                if selected || loaded {
                    Label(loaded ? "Loaded" : "Selected", systemImage: "circle.fill")
                        .font(.caption.weight(.semibold)).foregroundStyle(.green)
                        .padding(7).background(.green.opacity(0.12), in: Capsule())
                }
            }
            Text(model.name).font(.system(.title3, design: .rounded).bold()).textSelection(.enabled)
            HStack {
                Label(model.size.map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) } ?? "Size unknown",
                      systemImage: "internaldrive")
                if let parameters = info?.details?.parameter_size { Text("· \(parameters)") }
            }.font(.callout).foregroundStyle(.secondary)
            if let capabilities = info?.capabilities, !capabilities.isEmpty {
                Text(capabilities.map { $0.capitalized }.joined(separator: " · "))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(.indigo)
                Text(usageGuide(capabilities)).font(.caption).foregroundStyle(.secondary)
            }
            if let quantization = info?.details?.quantization_level {
                Text("Quantization: \(quantization)").font(.caption).foregroundStyle(.secondary)
            }
            if !roles.isEmpty {
                Text("Use: " + roles.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Select as chat model, or assign in Mac Manage for commands or screen AI.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let date = ModelUsage.lastUsed(model.name) {
                Text("Last used in MacPulse: \(date.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Last use in MacPulse: not recorded").font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            HStack {
                Button(selected ? "Selected" : "Use for chat", action: select).disabled(selected)
                Spacer(minLength: 2)
                if working { ProgressView().controlSize(.small) }
                if loaded {
                    Button("Unload", action: unload)
                } else {
                    Button(role: .destructive, action: remove) { Image(systemName: "trash") }
                        .help("Review model removal")
                }
            }
        }
        .padding(16).frame(maxWidth: .infinity, minHeight: 225, maxHeight: .infinity, alignment: .leading)
        .modifier(GlassCard(tint: selected ? .green : .indigo, active: selected || loaded))
        .opacity(working ? 0.5 : 1)
        .task(id: model.name) { info = try? await client.modelInfo(model.name) }
    }
}
