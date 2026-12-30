import SwiftUI
import AppKit

private struct LocalAssetModel: Identifiable, Sendable {
    let url: URL
    let name: String
    let kind: String
    let bytes: Int64
    var id: String { url.path }

    static func discover() -> [Self] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let roots = [
            home.appending(path: "Downloads/work/ai-video-bot/.toolchain_models"),
            home.appending(path: ".cache/huggingface/hub")
        ]
        return roots.flatMap { root -> [Self] in
            let entries = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
            return entries.compactMap { url in
                let raw = url.lastPathComponent
                guard raw.hasPrefix("models--") || root.lastPathComponent == ".toolchain_models" else { return nil }
                guard (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { return nil }
                let name = raw.replacingOccurrences(of: "models--", with: "").replacingOccurrences(of: "--", with: "/")
                let lower = name.lowercased()
                let kind: String
                if ["whisper", "kokoro", "piper", "chatterbox", "speech", "tts", "audio"].contains(where: lower.contains) { kind = "Audio / speech" }
                else if ["ltx", "wan", "video", "cogvideo"].contains(where: lower.contains) { kind = "Video" }
                else if ["diffusion", "flux", "image", "stable-diffusion"].contains(where: lower.contains) { kind = "Image" }
                else { kind = "Other" }
                var size: Int64 = 0
                if let files = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles]) {
                    for case let file as URL in files {
                        if let v = try? file.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey, .isSymbolicLinkKey]),
                           v.isRegularFile == true, v.isSymbolicLink != true { size += Int64(v.fileSize ?? 0) }
                    }
                }
                return Self(url: url, name: name, kind: kind, bytes: size)
            }
        }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

struct LocalModelsWorkspace: View {
    let client: OllamaClient
    @State private var assets: [LocalAssetModel] = []
    @State private var loading = false
    @State private var filter = "All"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                OllamaModelsView(client: client)
                VStack(alignment: .leading, spacing: 12) {
                    HStack {
                        WorkspaceSectionHeader(title: "Other local models", subtitle: "Speech, video aur image model folders.", icon: "waveform")
                        Spacer()
                        Button("Refresh") { refresh() }.disabled(loading)
                    }
                    WorkspaceMenu(title: "Type", selection: $filter, options: ["All", "Audio / speech", "Video", "Image", "Other"])
                        .frame(maxWidth: 210)
                    if loading { ProgressView().controlSize(.small) }
                    else if assets.isEmpty { Text("Known model folders mein assets nahi mile.").foregroundStyle(.secondary) }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 12)], spacing: 12) {
                        ForEach(assets.filter { filter == "All" || $0.kind == filter }) { asset in
                            VStack(alignment: .leading, spacing: 8) {
                                Label(asset.kind, systemImage: asset.kind == "Video" ? "film" : "waveform")
                                    .font(.caption.weight(.semibold)).foregroundStyle(.indigo)
                                Text(asset.name).font(.headline).textSelection(.enabled)
                                Text(ByteCountFormatter.string(fromByteCount: asset.bytes, countStyle: .file))
                                    .foregroundStyle(.secondary)
                                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([asset.url]) }
                            }.frame(maxWidth: .infinity, alignment: .leading).padding(14).modifier(GlassCard(tint: .purple))
                        }
                    }
                }.padding(16).modifier(GlassCard())
            }.padding(24).frame(maxWidth: .infinity, alignment: .leading)
        }.background { WorkspaceBackdrop() }
            .task { refresh() }
    }

    private func refresh() {
        guard !loading else { return }
        loading = true
        Task { @MainActor in
            assets = await Task.detached(priority: .utility) { LocalAssetModel.discover() }.value
            loading = false
        }
    }
}
