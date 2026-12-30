import SwiftUI
import AppKit
import UniformTypeIdentifiers

private enum ScreenMode: String, CaseIterable, Identifiable {
    case explain = "Analyze & explain", issues = "Find issues", suggestions = "Suggest improvements", extract = "Extract content", regenerate = "Regenerate UI"
    var id: Self { self }
    var icon: String {
        switch self {
        case .explain: "sparkles"
        case .issues: "exclamationmark.triangle"
        case .suggestions: "lightbulb"
        case .extract: "doc.text"
        case .regenerate: "wand.and.stars"
        }
    }
}

private struct ScreenReview: Decodable {
    let summary: String?
    let issues: [String]?
    let suggestions: [String]?
    let extracted: String?
    let findings: [ScreenFinding]?
}

private struct ScreenEntry: Identifiable {
    let id = UUID()
    let date = Date()
    let image: NSImage
    let title: String
    let review: ScreenReview?
    let raw: String
}

struct ScreenWorkspaceView: View {
    @ObservedObject var environment: AppEnvironment
    @AppStorage("visionModel") private var visionModel = "qwen2.5vl:7b"
    @State private var mode = ScreenMode.explain
    @State private var image: NSImage?
    @State private var generated: NSImage?
    @State private var review: ScreenReview?
    @State private var raw = ""
    @State private var instruction = ""
    @State private var busy = false
    @State private var status = ""
    @State private var cropping = false
    @State private var targets: [LocalIntegrations.CaptureTarget] = []
    @State private var targetID = ""
    @State private var loadingTargets = false
    @State private var choosingSource = false
    @State private var pendingBrowser: LocalIntegrations.CaptureTarget?
    @State private var tabBrowser: LocalIntegrations.CaptureTarget?
    @State private var history: [ScreenEntry] = []
    @State private var showHistory = false
    @State private var mapSolutions = false
    @State private var mapPreview = false
    @State private var selectedFinding: Int?

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    modeBar
                    if geo.size.width >= 850 {
                        HStack(alignment: .top, spacing: 16) {
                            capturePanel.frame(maxWidth: .infinity)
                            resultPanel.frame(maxWidth: .infinity)
                        }
                    } else {
                        capturePanel
                        resultPanel
                    }
                    if !environment.screenshots.records.isEmpty { screenshotHistoryPanel }
                    if !history.isEmpty { historyPanel }
                }
                .padding(22).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background { WorkspaceBackdrop() }
        .onAppear { receivePendingImage() }
        .onChange(of: environment.pendingScreenImage) { _, _ in receivePendingImage() }
        .onAppear { receivePendingImage() }
        .task { await refreshTargets() }
        .sheet(isPresented: $choosingSource, onDismiss: {
            if let browser = pendingBrowser {
                pendingBrowser = nil
                tabBrowser = browser
            }
        }) {
            CaptureSourcePicker(targets: targets, selected: $targetID, integrations: environment.integrations,
                                close: { choosingSource = false }, use: { id in
                targetID = id
                choosingSource = false
                if let target = targets.first(where: { $0.id == id }), target.browser != nil {
                    pendingBrowser = target
                } else { captureSelected(id: id) }
            })
        }
        .sheet(item: $tabBrowser) { browser in
            BrowserTabPicker(browser: browser, integrations: environment.integrations, cancel: { tabBrowser = nil },
                             capture: { tab in
                tabBrowser = nil
                captureTab(tab)
            }, current: { tab in
                tabBrowser = nil
                captureTab(tab)
            })
        }
        .sheet(isPresented: $mapPreview) {
            if let image, !locatedFindings.isEmpty {
                VStack(spacing: 12) {
                    HStack {
                        Label("Screen annotations", systemImage: "viewfinder").font(.title3.bold())
                        Spacer()
                        Button("Copy image") { copyMap() }
                        Button("Save image") { saveMap() }
                        Button("Done") { mapPreview = false }
                    }
                    ScrollView {
                        ScreenIssueMap(image: image, findings: locatedFindings, solutions: mapSolutions,
                                       selected: selectedFinding, onSelect: { selectedFinding = $0 })
                    }
                }.padding(18).frame(minWidth: 760, idealWidth: 1000, minHeight: 500, idealHeight: 740)
            }
        }
        .sheet(isPresented: $cropping) {
            if let image {
                ScreenCropSheet(image: image, cancel: { cropping = false }, apply: { cropped in
                    self.image = cropped
                    clearResult()
                    cropping = false
                })
            }
        }
    }

    private var modeBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { modeButtons }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 150))], spacing: 6) { modeButtons }
        }
        .padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 17))
    }

    @ViewBuilder private var modeButtons: some View {
        ForEach(ScreenMode.allCases) { item in
            Button { mode = item } label: {
                Label(item.rawValue, systemImage: item.icon)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 10).padding(.vertical, 9)
                    .frame(maxWidth: .infinity)
                    .foregroundStyle(mode == item ? Color.white : Color.primary)
                    .background(mode == item ? Color.indigo : Color.clear, in: RoundedRectangle(cornerRadius: 11))
            }.buttonStyle(.plain).pointerCursor().disabled(busy)
        }
    }

    private var capturePanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Captured screen", systemImage: "display").font(.system(.title3, design: .rounded).bold())
                Spacer()
                Button {
                    if let image {
                        environment.editScreenshot(image) { edited in
                            self.image = edited
                            clearResult()
                            status = "Image updated."
                        }
                    }
                } label: { Label("Edit", systemImage: "pencil.and.outline") }
                    .help("Open screenshot editor").disabled(image == nil || busy)
            }
            HStack {
                Button { choosingSource = true } label: {
                    HStack {
                        Image(systemName: "rectangle.on.rectangle")
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Capture source").font(.caption).foregroundStyle(.secondary)
                            Text(targets.first(where: { $0.id == targetID })?.title ?? "Choose source")
                                .font(.subheadline.weight(.semibold)).lineLimit(1)
                        }
                        Spacer()
                        Image(systemName: "square.grid.2x2").foregroundStyle(.indigo)
                    }.workspaceInput()
                }.buttonStyle(.plain).pointerCursor().disabled(loadingTargets || busy)
                Button {
                    Task { @MainActor in
                        if !CGPreflightScreenCaptureAccess() { _ = CGRequestScreenCaptureAccess() }
                        await refreshTargets()
                    }
                } label: { Image(systemName: "arrow.clockwise") }
                    .help("Refresh displays and windows").disabled(loadingTargets || busy)
            }
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
                    .frame(maxWidth: .infinity).frame(minHeight: 180, maxHeight: 390)
                    .background(.black.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
            } else {
                VStack(spacing: 10) {
                    Image(systemName: "viewfinder").font(.system(size: 40, weight: .light)).foregroundStyle(.indigo)
                    Text("Screen capture karein ya image select karein.")
                        .font(.callout).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity, minHeight: 205)
                    .background(.indigo.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
            }
            HStack {
                Button {
                    if let image {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.writeObjects([image])
                        status = "Image clipboard par copy ho gayi."
                    }
                } label: { Label("Copy image", systemImage: "doc.on.clipboard") }.disabled(image == nil)
                fileButton
            }
            if busy { ProgressView("Capturing…").controlSize(.small) }
            if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
        }.padding(16).modifier(GlassCard(tint: .blue))
    }

    private func captureSelected(id: String) {
            busy = true; status = "Screen capture ho rahi hai…"
            Task { @MainActor in
                defer {
                    busy = false
                    WorkspaceActivation.showMainWindow()
                }
                do {
                    guard let target = targets.first(where: { $0.id == id }) else {
                        status = "Capture source select karein aur refresh karein."; return
                    }
                    do {
                        let capture = try await environment.integrations.captureWorkspaceTarget(target)
                        let captured = NSImage(cgImage: capture, size: .zero)
                        image = captured
                        environment.screenshots.add(captured)
                        clearResult()
                        status = "Screen captured."
                    } catch where target.browser != nil {
                        let reason = error.localizedDescription
                        let capture = try await environment.integrations.captureTarget(target)
                        let captured = NSImage(cgImage: capture, size: .zero)
                        image = captured
                        environment.screenshots.add(captured)
                        clearResult()
                        status = "Browser window captured; full page unavailable: " + reason
                    }
                } catch { status = error.localizedDescription }
            }
    }

    private func captureTab(_ tab: BrowserTab) {
        busy = true
        status = "Selected tab ka full page capture ho raha hai…"
        Task { @MainActor in
            defer {
                busy = false
                WorkspaceActivation.showMainWindow()
            }
            do {
                let capture = try await environment.integrations.captureBrowserTab(tab)
                let captured = NSImage(cgImage: capture, size: .zero)
                image = captured
                environment.screenshots.add(captured)
                clearResult()
                status = "Selected tab captured."
            } catch { status = error.localizedDescription }
        }
    }

    @MainActor private func refreshTargets() async {
        loadingTargets = true
        defer { loadingTargets = false }
        do {
            targets = try await environment.integrations.captureTargets()
            if !targets.contains(where: { $0.id == targetID }) { targetID = targets.first?.id ?? "" }
        } catch {
            targets = []; targetID = ""
            status = error.localizedDescription
        }
    }

    private var fileButton: some View {
        Button {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.image]
            panel.allowsMultipleSelection = false
            if panel.runModal() == .OK, let url = panel.url, let selected = NSImage(contentsOf: url) {
                image = selected; clearResult(); status = "Image loaded."
            }
        } label: { Label("Select image", systemImage: "folder") }.disabled(busy)
    }

    private var resultPanel: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(mode.rawValue, systemImage: mode.icon).font(.system(.title3, design: .rounded).bold())
            TextField("Optional instructions…", text: $instruction, axis: .vertical)
                .textFieldStyle(.plain).workspaceInput().lineLimit(2...5)
            Button {
                perform()
            } label: {
                Label(mode == .regenerate ? "Generate concept" : "Run analysis", systemImage: "sparkles")
            }.buttonStyle(PremiumButtonStyle(prominent: true)).disabled(image == nil || busy)
            if busy { ProgressView("Processing…").controlSize(.small) }
            if !status.isEmpty { Text(status).font(.caption).foregroundStyle(.secondary).textSelection(.enabled) }
            if let generated {
                Image(nsImage: generated).resizable().scaledToFit().frame(maxHeight: 330)
                Button("Use concept as reference") { image = generated; clearResult() }
            }
            if let image, !locatedFindings.isEmpty {
                HStack {
                    Picker("Annotation", selection: $mapSolutions) {
                        Text("Issues").tag(false)
                        Text("Solutions").tag(true)
                    }.pickerStyle(.segmented)
                    Button { mapPreview = true } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                        .help("Open full annotation image")
                }
                ScreenIssueMap(image: image, findings: locatedFindings, solutions: mapSolutions,
                               selected: selectedFinding, onSelect: { selectedFinding = $0 })
                HStack {
                    Button { copyMap() } label: { Label("Copy image", systemImage: "doc.on.clipboard") }
                    Button { saveMap() } label: { Label("Save image", systemImage: "square.and.arrow.down") }
                }
                Button {
                    generateFromFindings()
                } label: { Label("Generate redesign", systemImage: "wand.and.stars") }
                .disabled(busy)
                Text("Redesign uses the configured local LAN Studio.")
                    .font(.caption2).foregroundStyle(.secondary)
            } else if let review {
                if mode == .issues || mode == .suggestions {
                    Text("The model did not locate any issues on the screenshot. Try again or use a vision model that supports bounding boxes.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if let summary = review.summary, !summary.isEmpty { section("Explanation", icon: "text.alignleft", items: [summary], tint: .indigo) }
                if let issues = review.issues, !issues.isEmpty { section("Issues", icon: "exclamationmark.triangle", items: issues, tint: .orange) }
                if let suggestions = review.suggestions, !suggestions.isEmpty { section("Suggestions", icon: "lightbulb", items: suggestions, tint: .green) }
                if let extracted = review.extracted, !extracted.isEmpty { section("Extracted content", icon: "doc.text", items: [extracted], tint: .blue) }
            }
            if !raw.isEmpty && mode != .issues && mode != .suggestions {
                HStack {
                    Button("Copy report") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(raw, forType: .string) }
                    Button("Export") { export() }
                }
            }
            Text(mode == .regenerate ? "Concept ke liye image local LAN Studio par jayegi." : "Analysis configured local vision model se hota hai.")
                .font(.caption).foregroundStyle(.secondary)
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).modifier(GlassCard(tint: .purple))
    }

    private func section(_ title: String, icon: String, items: [String], tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("\(title) · \(items.count)", systemImage: icon).font(.headline).foregroundStyle(tint)
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                Text(item).font(.callout).textSelection(.enabled)
            }
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
            .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
    }

    private var screenshotHistoryPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Screenshot history", systemImage: "photo.stack").font(.headline)
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(environment.screenshots.records) { record in
                        if let saved = environment.screenshots.image(record) {
                            VStack(alignment: .leading, spacing: 5) {
                                Button {
                                    image = saved; clearResult(); status = "Screenshot loaded."
                                } label: {
                                    Image(nsImage: saved).resizable().scaledToFit().frame(width: 130, height: 76)
                                    Text(AnnouncementTime.display(record.date)).font(.caption)
                                }.buttonStyle(.plain).pointerCursor()
                                Button("Remove") { environment.screenshots.remove(record) }.font(.caption)
                            }.padding(8).modifier(GlassCard())
                        }
                    }
                }
            }
        }.padding(16).modifier(GlassCard())
    }

    private var historyPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Recent analyses", systemImage: "clock.arrow.circlepath").font(.headline)
                Spacer()
                Button(showHistory ? "Show less" : "View all") { showHistory.toggle() }
            }
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(Array(history.prefix(showHistory ? history.count : 4))) { entry in
                        Button {
                            image = entry.image; review = entry.review; raw = entry.raw; generated = nil
                            mapSolutions = false; selectedFinding = nil
                            if entry.title == ScreenMode.issues.rawValue { mode = .issues }
                            if entry.title == ScreenMode.suggestions.rawValue { mode = .suggestions; mapSolutions = true }
                            status = "Previous analysis loaded."
                        } label: {
                            HStack {
                                Image(nsImage: entry.image).resizable().scaledToFit().frame(width: 58, height: 42)
                                VStack(alignment: .leading) {
                                    Text(entry.title).font(.subheadline.bold())
                                    Text(AnnouncementTime.display(entry.date)).font(.caption).foregroundStyle(.secondary)
                                }
                            }.padding(10).modifier(GlassCard())
                        }.buttonStyle(.plain).pointerCursor().disabled(busy)
                    }
                }
            }
        }.padding(16).modifier(GlassCard())
    }

    private func receivePendingImage() {
        guard let incoming = environment.pendingScreenImage else { return }
        image = incoming
        clearResult()
        status = "Edited screenshot loaded."
        environment.pendingScreenImage = nil
    }

    private var locatedFindings: [ScreenFinding] {
        (review?.findings ?? []).filter { $0.bounds != nil && !($0.issue ?? "").isEmpty }
    }

    private func generateFromFindings() {
        guard let image, !locatedFindings.isEmpty else { return }
        let fixes = locatedFindings.enumerated().map { index, finding in
            "\(index + 1). \(finding.heading): \(finding.issue ?? "") — \(finding.fix)"
        }.joined(separator: "\n")
        busy = true; status = "Generating a redesign from the reference…"
        Task { @MainActor in
            defer { busy = false }
            do {
                let data = try png(image)
                let result = try await environment.integrations.regenerateImage(data, instruction: """
                Create an improved UI screenshot using this reference. Preserve the screen's
                content and overall layout. Apply only these localized fixes:
                \(fixes)
                """)
                guard let concept = NSImage(data: result) else { throw OllamaError.invalidResponse }
                generated = concept
                status = "Redesign concept ready."
            } catch { status = error.localizedDescription }
        }
    }

    private func annotationImage() -> NSImage? {
        guard let image, !locatedFindings.isEmpty else { return nil }
        return ScreenIssueMap(image: image, findings: locatedFindings, solutions: mapSolutions).renderedImage()
    }
    private func copyMap() {
        guard let image = annotationImage() else { status = "Could not render annotation image."; return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([image])
        status = "Annotation image copied."
    }
    private func saveMap() {
        guard let image = annotationImage() else { status = "Could not render annotation image."; return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = mapSolutions ? "Screen solutions.png" : "Screen issues.png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try png(image).write(to: url, options: .atomic); status = "Annotation image saved." }
        catch { status = error.localizedDescription }
    }
    private func clearResult() {
        review = nil; raw = ""; generated = nil; mapSolutions = false; selectedFinding = nil
    }
    private func png(_ image: NSImage) throws -> Data {
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
              let data = bitmap.representation(using: .png, properties: [:]) else { throw CocoaError(.fileWriteUnknown) }
        return data
    }
    private func perform() {
        guard let image else { return }
        let chosenMode = mode
        let extra = instruction
        busy = true; status = ""; clearResult()
        Task { @MainActor in
            defer { busy = false }
            do {
                let data = try png(image)
                if chosenMode == .regenerate {
                    let output = try await environment.integrations.regenerateImage(data, instruction: extra)
                    guard let concept = NSImage(data: output) else { throw OllamaError.invalidResponse }
                    generated = concept
                    status = "UI concept ready hai."
                } else {
                    let focus: String
                    switch chosenMode {
                    case .explain: focus = "Describe the screen and identify issues and improvements."
                    case .issues: focus = "Focus on concrete usability and visual issues."
                    case .suggestions: focus = "Focus on actionable improvements."
                    case .extract: focus = "Transcribe the visible text into extracted."
                    case .regenerate: focus = ""
                    }
                    let prompt: String
                    if chosenMode == .issues || chosenMode == .suggestions {
                        let task = chosenMode == .suggestions
                            ? "Identify actionable visual improvements. For each, describe the current weakness and the specific improvement."
                            : "Inspect the supplied screenshot for concrete visual usability issues."
                        prompt = """
                        \(task)
                        Locate each issue precisely on the visible image. Return only JSON:
                        {"summary":"short summary","issues":[],"suggestions":[],"extracted":"",
                         "findings":[{"title":"section name","issue":"specific problem",
                         "solution":"specific practical fix, or empty if uncertain",
                         "x1":0,"y1":0,"x2":100,"y2":100}]}
                        Coordinates are normalized to 0..1000 over the entire supplied image,
                        origin top left. Box only the affected visible section, not the whole
                        screenshot. Return one finding per distinct problem, at most 8.
                        Do not invent locations or issues. Use an empty findings array if none
                        can be located. Describe findings in concise natural Hinglish.
                        User instructions: \(extra)
                        """
                    } else {
                        prompt = """
                        Inspect this screenshot. \(focus) Respond in natural Hinglish. Return only JSON:
                        {"summary":"...","issues":["..."],"suggestions":["..."],"extracted":"..."}
                        Use empty arrays or empty string for irrelevant fields. User instructions: \(extra)
                        """
                    }
                    let answer: String
                    if chosenMode == .issues || chosenMode == .suggestions {
                        let number: [String: Any] = ["type": "number", "minimum": 0, "maximum": 1000]
                        let finding: [String: Any] = [
                            "type": "object", "properties": [
                                "title": ["type": "string"], "issue": ["type": "string"],
                                "solution": ["type": "string"], "x1": number, "y1": number,
                                "x2": number, "y2": number
                            ], "required": ["title", "issue", "solution", "x1", "y1", "x2", "y2"],
                            "additionalProperties": false
                        ]
                        let schema: [String: Any] = [
                            "type": "object", "properties": [
                                "summary": ["type": "string"], "issues": ["type": "array", "items": ["type": "string"]],
                                "suggestions": ["type": "array", "items": ["type": "string"]],
                                "extracted": ["type": "string"],
                                "findings": ["type": "array", "items": finding, "maxItems": 8]
                            ], "required": ["summary", "issues", "suggestions", "extracted", "findings"],
                            "additionalProperties": false
                        ]
                        answer = try await environment.ollama.structuredVision(prompt, image: data, model: visionModel, schema: schema)
                    } else {
                        answer = try await environment.ollama.conversation(
                            [ChatMessage(role: "user", content: prompt, images: [data.base64EncodedString()])],
                            modelOverride: visionModel)
                    }
                    raw = answer
                    func decodeReview(_ value: String) -> ScreenReview? {
                        guard let start = value.firstIndex(of: "{"), let end = value.lastIndex(of: "}"), start <= end else { return nil }
                        return try? JSONDecoder().decode(ScreenReview.self, from: Data(value[start...end].utf8))
                    }
                    review = decodeReview(answer)
                    if review == nil && (chosenMode == .issues || chosenMode == .suggestions) {
                        // Some vision models wrap or truncate their first response.
                        let retry = try await environment.ollama.structuredVision(
                            "Return a compact JSON object matching the schema. At most 3 visible findings. \(prompt)",
                            image: data, model: visionModel, schema: [
                                "type": "object", "properties": [
                                    "summary": ["type": "string"], "issues": ["type": "array", "items": ["type": "string"]],
                                    "suggestions": ["type": "array", "items": ["type": "string"]],
                                    "extracted": ["type": "string"],
                                    "findings": ["type": "array", "items": [
                                        "type": "object", "properties": [
                                            "title": ["type": "string"], "issue": ["type": "string"], "solution": ["type": "string"],
                                            "x1": ["type": "number"], "y1": ["type": "number"],
                                            "x2": ["type": "number"], "y2": ["type": "number"]
                                        ], "required": ["title", "issue", "solution", "x1", "y1", "x2", "y2"]
                                    ]]
                                ], "required": ["summary", "issues", "suggestions", "extracted", "findings"]
                            ])
                        raw = retry
                        review = decodeReview(retry)
                    }
                    if review == nil {
                        status = "The vision model did not return a valid report. Check the selected vision model."
                    } else if chosenMode == .issues || chosenMode == .suggestions {
                        mapSolutions = chosenMode == .suggestions
                        status = locatedFindings.isEmpty ? "No reliable locations returned." : "\(locatedFindings.count) sections marked on the reference."
                    }
                    history.insert(ScreenEntry(image: image, title: chosenMode.rawValue, review: review, raw: raw), at: 0)
                    if history.count > 20 { history.removeLast() }
                }
            } catch { status = error.localizedDescription }
        }
    }
    private func export() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = "Screen review.txt"
        if panel.runModal() == .OK, let url = panel.url {
            do { try raw.write(to: url, atomically: true, encoding: .utf8) }
            catch { status = error.localizedDescription }
        }
    }
}

private struct ScreenCropSheet: View {
    let image: NSImage
    let cancel: () -> Void
    let apply: (NSImage) -> Void
    @State private var start: CGPoint?
    @State private var end: CGPoint?
    private var selection: CGRect? {
        guard let start, let end else { return nil }
        return CGRect(x: min(start.x, end.x), y: min(start.y, end.y),
                      width: abs(start.x - end.x), height: abs(start.y - end.y))
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Crop screenshot").font(.system(.title2, design: .rounded).bold())
            Text("Image par drag karke area select karein.").foregroundStyle(.secondary)
            GeometryReader { geo in
                let scale = min(geo.size.width / max(1, image.size.width), geo.size.height / max(1, image.size.height))
                let w = image.size.width * scale, h = image.size.height * scale
                ZStack(alignment: .topLeading) {
                    Image(nsImage: image).resizable().frame(width: w, height: h)
                    if let selection {
                        Rectangle().fill(.indigo.opacity(0.22)).overlay(Rectangle().stroke(.indigo, lineWidth: 2))
                            .frame(width: selection.width, height: selection.height)
                            .offset(x: selection.minX, y: selection.minY)
                    }
                }.frame(width: w, height: h).contentShape(Rectangle()).clipped()
                    .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                        if start == nil { start = value.startLocation }
                        end = CGPoint(x: min(w, max(0, value.location.x)), y: min(h, max(0, value.location.y)))
                    })
                    .onChange(of: selection) { _, _ in }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }.frame(height: 330)
            HStack {
                Spacer()
                Button("Cancel", action: cancel)
                Button("Apply crop") { crop() }.buttonStyle(PremiumButtonStyle(prominent: true))
                    .disabled((selection?.width ?? 0) < 5 || (selection?.height ?? 0) < 5)
            }
        }.padding(22).frame(width: 620)
    }
    private func crop() {
        guard let rect = selection, let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return }
        // The image is fitted in the 330 point preview with 576 points of available width.
        let scale = min(576 / max(1, image.size.width), 330 / max(1, image.size.height))
        let sx = CGFloat(cg.width) / max(1, image.size.width * scale)
        let sy = CGFloat(cg.height) / max(1, image.size.height * scale)
        let pixels = CGRect(x: rect.minX * sx, y: rect.minY * sy, width: rect.width * sx, height: rect.height * sy)
            .integral.intersection(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        if let cropped = cg.cropping(to: pixels) { apply(NSImage(cgImage: cropped, size: .zero)) }
    }
}

@MainActor
private enum WorkspaceActivation {
    static func showMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        guard let window = NSApp.windows.first(where: { $0.title == "MacPulse Local" && !($0 is NSPanel) }) else { return }
        if window.isMiniaturized { window.deminiaturize(nil) }
        if let sheet = window.attachedSheet {
            window.orderFront(nil)
            sheet.makeKeyAndOrderFront(nil)
        } else { window.makeKeyAndOrderFront(nil) }
    }
}

@MainActor
private final class CapturePreviews: ObservableObject {
    @Published var images: [String: NSImage] = [:]
    @Published var failed: Set<String> = []
    @Published var activating: String?
    private var activation: Task<Void, Never>?
    private var queued: Set<String> = []
    private var queue: [LocalIntegrations.CaptureTarget] = []
    private var running = false

    func activatePreview(_ target: LocalIntegrations.CaptureTarget) {
        guard target.kind == .window, images[target.id] == nil, activating != target.id else { return }
        let previous = activation
        previous?.cancel()
        activating = target.id
        activation = Task { @MainActor in
            await previous?.value
            guard !Task.isCancelled else { return }
            defer { WorkspaceActivation.showMainWindow() }
            if let image = try? await AccessibleBrowserCapture.preview(target), !Task.isCancelled {
                images[target.id] = NSImage(cgImage: image, size: .zero)
                failed.remove(target.id)
            } else if !Task.isCancelled { failed.insert(target.id) }
            if activating == target.id { activating = nil }
        }
    }

    func finishActivation() async {
        let pending = activation
        pending?.cancel()
        await pending?.value
        activating = nil
        activation = nil
    }
    func request(_ target: LocalIntegrations.CaptureTarget, integrations: LocalIntegrations) {
        guard images[target.id] == nil, !failed.contains(target.id), queued.insert(target.id).inserted else { return }
        queue.append(target)
        guard !running else { return }
        running = true
        Task { @MainActor in
            defer { running = false }
            while !queue.isEmpty {
                let next = queue.removeFirst()
                if let image = try? await integrations.captureTarget(next, thumbnail: true), Self.hasDetail(image) {
                    images[next.id] = NSImage(cgImage: image, size: .zero)
                } else if images[next.id] == nil { failed.insert(next.id) }
                queued.remove(next.id)
            }
        }
    }

    private static func hasDetail(_ image: CGImage) -> Bool {
        var pixels = [UInt8](repeating: 0, count: 32 * 24)
        let valid = pixels.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: 32, height: 24, bitsPerComponent: 8,
                                          bytesPerRow: 32, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: 32, height: 24))
            return true
        }
        guard valid, let low = pixels.min(), let high = pixels.max() else { return false }
        return Int(high) - Int(low) > 8
    }
}

@MainActor
private final class BrowserTabPreviews: ObservableObject {
    @Published var images: [String: NSImage] = [:]
    @Published var loading: String?
    @Published var error = ""
    private var task: Task<Void, Never>?

    func select(_ tab: BrowserTab, integrations: LocalIntegrations) {
        let previous = task
        previous?.cancel()
        loading = tab.id
        error = ""
        task = Task { @MainActor in
            await previous?.value
            guard !Task.isCancelled else { return }
            defer {
                WorkspaceActivation.showMainWindow()
                if loading == tab.id { loading = nil }
            }
            guard images[tab.id] == nil else { return }
            do {
                let image = try await integrations.previewBrowserTab(tab)
                if !Task.isCancelled { images[tab.id] = NSImage(cgImage: image, size: .zero) }
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
        }
    }

    func stop() async {
        let pending = task
        pending?.cancel()
        await pending?.value
        task = nil
        loading = nil
    }
}

private struct BrowserTabPicker: View {
    let browser: LocalIntegrations.CaptureTarget
    let integrations: LocalIntegrations
    let cancel: () -> Void
    let capture: (BrowserTab) -> Void
    let current: (BrowserTab) -> Void
    @State private var tabs: [BrowserTab] = []
    @State private var selection = ""
    @State private var search = ""
    @State private var loading = true
    @State private var error = ""
    @StateObject private var previews = BrowserTabPreviews()

    private var visible: [BrowserTab] {
        tabs.filter { search.isEmpty || ($0.title + " " + $0.url).localizedCaseInsensitiveContains(search) }
    }
    private var windows: [String] {
        var seen = Set<String>()
        return visible.compactMap { seen.insert($0.windowID).inserted ? $0.windowID : nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            WorkspaceSectionHeader(title: "Choose browser tab", subtitle: browser.browser ?? "Browser", icon: "rectangle.stack")
            TextField("Search tab title or URL", text: $search).textFieldStyle(.plain).workspaceInput()
            if loading {
                ProgressView("Tabs load ho rahe hain…").frame(maxWidth: .infinity, minHeight: 160)
            } else if !error.isEmpty {
                Text(error).font(.callout).foregroundStyle(.orange).textSelection(.enabled)
            } else if visible.isEmpty {
                Text("Matching tabs nahi mile.").foregroundStyle(.secondary)
            } else {
                HStack(alignment: .top, spacing: 14) {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(windows, id: \.self) { window in
                            Text("Window \((windows.firstIndex(of: window) ?? 0) + 1)")
                                .font(.caption.weight(.bold)).foregroundStyle(.secondary).padding(.top, 5)
                        ForEach(visible.filter { $0.windowID == window }) { tab in
                            Button { selection = tab.id } label: {
                                HStack(spacing: 10) {
                                    Image(systemName: selection == tab.id ? "checkmark.circle.fill" : "globe")
                                        .foregroundStyle(.indigo)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(tab.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                                        if !tab.url.isEmpty {
                                            Text(tab.url).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                    }
                                    Spacer()
                                    if tab.index == tab.activeIndex { Text("Active").font(.caption2).foregroundStyle(.secondary) }
                                }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                                    .background(selection == tab.id ? Color.indigo.opacity(0.14) : Color.secondary.opacity(0.06),
                                                in: RoundedRectangle(cornerRadius: 10))
                            }.buttonStyle(.plain).pointerCursor()
                        }
                        }
                    }
                }.frame(width: 330, height: 280)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Tab preview").font(.headline)
                    ZStack {
                        RoundedRectangle(cornerRadius: 12).fill(.indigo.opacity(0.08))
                        if let image = previews.images[selection] {
                            Image(nsImage: image).resizable().scaledToFit()
                        } else if previews.loading == selection {
                            ProgressView()
                        } else {
                            Image(systemName: "rectangle.on.rectangle").font(.title).foregroundStyle(.secondary)
                        }
                    }.frame(width: 300, height: 190)
                    if !previews.error.isEmpty {
                        Text(previews.error).font(.caption).foregroundStyle(.orange)
                        Button("Retry preview") { previewSelection() }
                    } else {
                        Text("Preview ke liye tab briefly open hota hai.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                }
            }
            HStack {
                Button("Cancel") { Task { await previews.stop(); cancel() } }
                Button("Capture current tab") {
                    if let tab = tabs.first(where: { $0.index == $0.activeIndex }) {
                        Task { await previews.stop(); current(tab) }
                    }
                }.disabled(loading || tabs.isEmpty)
                Spacer()
                Button("Capture selected tab") {
                    if let tab = tabs.first(where: { $0.id == selection }) {
                        Task { await previews.stop(); capture(tab) }
                    }
                }.buttonStyle(PremiumButtonStyle(prominent: true)).disabled(selection.isEmpty || loading)
            }
        }.padding(20).frame(width: 700).fixedSize(horizontal: false, vertical: true)
            .onChange(of: selection) { _, _ in previewSelection() }
            .onDisappear { Task { await previews.stop() } }
            .task {
                do {
                    tabs = try await integrations.browserTabs(for: browser)
                    selection = tabs.first(where: { browser.title.localizedCaseInsensitiveContains($0.title) && $0.index == $0.activeIndex })?.id
                        ?? tabs.first(where: { $0.index == $0.activeIndex })?.id ?? ""
                } catch { self.error = error.localizedDescription }
                loading = false
            }
    }

    private func previewSelection() {
        if let tab = tabs.first(where: { $0.id == selection }) {
            previews.select(tab, integrations: integrations)
        }
    }
}

private struct CaptureSourcePicker: View {
    let targets: [LocalIntegrations.CaptureTarget]
    @Binding var selected: String
    let integrations: LocalIntegrations
    let close: () -> Void
    let use: (String) -> Void
    @StateObject private var previews = CapturePreviews()
    @State private var filter = "All"
    @State private var search = ""
    @State private var choice = ""
    @State private var browserFilter = "All browsers"
    private var browsers: [String] { Array(Set(targets.compactMap(\.browser))).sorted() }

    private var visible: [LocalIntegrations.CaptureTarget] {
        targets.filter { target in
            let matches: Bool
            switch filter {
            case "Displays": matches = target.kind != .window
            case "Windows": matches = target.kind == .window
            case "Browsers": matches = target.browser != nil
            default: matches = true
            }
            return matches && (filter != "Browsers" || browserFilter == "All browsers" || target.browser == browserFilter)
                && (search.isEmpty || target.title.localizedCaseInsensitiveContains(search))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            WorkspaceSectionHeader(title: "Choose capture source", subtitle: "Display, desktop ya app window select karein.", icon: "rectangle.on.rectangle")
            HStack {
                Picker("Sources", selection: $filter) {
                    ForEach(["All", "Displays", "Windows", "Browsers"], id: \.self) { Text($0).tag($0) }
                }.pickerStyle(.segmented)
                TextField("Search sources", text: $search).textFieldStyle(.plain).workspaceInput()
            }
            if filter == "Browsers" {
                WorkspaceMenu(title: "Browser", selection: $browserFilter, options: ["All browsers"] + browsers)
            }
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 165), spacing: 10)], spacing: 10) {
                    ForEach(visible) { target in
                        Button {
                            choice = target.id
                            if previews.failed.contains(target.id) ||
                                (target.browser != nil && previews.images[target.id] == nil) {
                                previews.activatePreview(target)
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 9).fill(.indigo.opacity(0.09))
                                    if let image = previews.images[target.id] {
                                        Image(nsImage: image).resizable().scaledToFit()
                                    } else if previews.activating == target.id {
                                        ProgressView().controlSize(.small)
                                    } else if previews.failed.contains(target.id) {
                                        Image(systemName: target.browser != nil ? "globe" : "macwindow")
                                            .font(.title).foregroundStyle(.indigo)
                                    } else { ProgressView().controlSize(.small) }
                                }.frame(height: 90)
                                Text(target.title).font(.caption.weight(.semibold)).lineLimit(2)
                                if previews.failed.contains(target.id) && previews.images[target.id] == nil {
                                    Text("Select to load preview").font(.caption2).foregroundStyle(.secondary)
                                }
                            }.padding(9).frame(maxWidth: .infinity, alignment: .leading)
                                .background(choice == target.id ? Color.indigo.opacity(0.15) : Color.secondary.opacity(0.06),
                                            in: RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(
                                    choice == target.id ? Color.indigo : Color.secondary.opacity(0.2), lineWidth: choice == target.id ? 2 : 1))
                        }.buttonStyle(.plain).pointerCursor()
                            .onAppear { previews.request(target, integrations: integrations) }
                    }
                }.padding(2)
            }.frame(height: 265)
            Text("Sirf current screen ke windows dikhaye ja rahe hain.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", action: close)
                Button("Use source") {
                    let id = choice
                    Task { @MainActor in
                        await previews.finishActivation()
                        selected = id
                        use(id)
                    }
                }.buttonStyle(PremiumButtonStyle(prominent: true)).disabled(choice.isEmpty)
            }
        }.padding(16).frame(width: 620).fixedSize(horizontal: false, vertical: true)
            .onAppear { choice = selected }
            .onDisappear { Task { await previews.finishActivation() } }
    }
}
