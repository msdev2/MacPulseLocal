import AppKit
import SwiftUI

struct ExplainView: View {
    @ObservedObject var environment: AppEnvironment
    let navigate: (String) -> Void
    @State private var search = ""
    @State private var selectedCategory = "All"
    @State private var copiedExample: String?

    private struct Example: Identifiable {
        let id = UUID()
        let text: String
        let language: String
    }

    private struct FeatureCard: Identifiable {
        let id = UUID()
        let category: String
        let title: String
        let subtitle: String
        let icon: String
        let tint: Color
        let steps: [String]
        let examples: [Example]
        let actionTitle: String?
        let action: (() -> Void)?
    }

    private struct SectionBanner: Identifiable {
        let id: String
        let title: String
        let subtitle: String
        let imageName: String
        let fallbackIcon: String
        let tint: Color
    }

    private let categories = ["All", "Voice", "Live Mac", "Apps & Web", "Screen AI", "MacPulse Tools"]

    private let banners: [SectionBanner] = [
        .init(
            id: "Voice",
            title: "Voice & Chat Assistant",
            subtitle: "Fast on-device MLX Whisper (Hindi, English, Hinglish) with Piper voice reply & enrolled speaker lock.",
            imageName: "explain_voice",
            fallbackIcon: "waveform.circle.fill",
            tint: .indigo
        ),
        .init(
            id: "Live Mac",
            title: "Live Mac Control & Cursor Follow",
            subtitle: "Real cursor halo tracks every live action across settings, windows, tabs, and shortcuts.",
            imageName: "explain_desktop",
            fallbackIcon: "cursorarrow.motionlines",
            tint: .blue
        ),
        .init(
            id: "Apps & Web",
            title: "Calendar, Messages, Mail, YouTube & Finder",
            subtitle: "Run real workflows across macOS apps with confirmation prompts before sending or moving files.",
            imageName: "explain_desktop",
            fallbackIcon: "square.grid.2x2.fill",
            tint: .teal
        ),
        .init(
            id: "Screen AI",
            title: "Screen AI & Screenshot Editor",
            subtitle: "Capture full screen or any region, add arrows/overlays, review layout, or regenerate UI concepts.",
            imageName: "explain_screen_ai",
            fallbackIcon: "viewfinder.circle.fill",
            tint: .purple
        ),
        .init(
            id: "MacPulse Tools",
            title: "Built-in MacPulse Tools",
            subtitle: "Control Mac Clear, Clipper search, Rewrite, Reminders, App Uninstaller, and Local Models straight from voice or chat.",
            imageName: "explain_workspace",
            fallbackIcon: "sparkles.rectangle.stack.fill",
            tint: .orange
        )
    ]

    private var features: [FeatureCard] {
        let voiceKey = environment.voice.binding(for: .voice).display
        let chatKey = environment.voice.binding(for: .chat).display
        let rewriteKey = environment.voice.binding(for: .rewrite).display
        let shotKey = environment.voice.binding(for: .screenshot).display
        let areaKey = environment.voice.binding(for: .areaScreenshot).display
        let clipKey = environment.voice.binding(for: .clipboard).display
        return [
            // Voice
            .init(
                category: "Voice",
                title: "Continuous Voice Chat (Hindi / English / Hinglish)",
                subtitle: "Speak naturally in Hindi, English, or mixed Hinglish. Uses Apple Silicon MLX Whisper Large V3 Turbo locally (~0.5–0.8s).",
                icon: "mic.fill",
                tint: .indigo,
                steps: [
                    "Press \(voiceKey) (or click the mic button in Chat).",
                    "Speak naturally — pause ~1.1 sec to send automatically.",
                    "Press Escape or \(voiceKey) again to stop listening."
                ],
                examples: [
                    .init(text: "आज मौसम कैसा है, short में बताओ।", language: "Hinglish"),
                    .init(text: "Need to post something on Facebook → (asks what) → trending topic from YouTube", language: "Multi-step"),
                    .init(text: "Change desktop wallpaper → (asks which) → Avengers", language: "Multi-step")
                ],
                actionTitle: "Open Chat",
                action: { environment.floatingPanel.showChat(environment: environment) }
            ),
            .init(
                category: "Voice",
                title: "Fast Voice Reply & Enrolled Speaker Lock",
                subtitle: "Replies speak in ~50 ms via local Piper Hindi voice (or switch to Chatterbox Studio in Settings). Enable 'Only enrolled voice' to ignore YouTube, system audio, and other people.",
                icon: "person.wave.2.fill",
                tint: .indigo,
                steps: [
                    "Open Mac Manage → Speaker recognition.",
                    "Click Enroll voice and read the Hindi + English prompts.",
                    "Adjust Match strictness (default 80% — raise to 84–88% in noisy rooms)."
                ],
                examples: [
                    .init(text: "Reply voice: Piper Hindi (Fast ~50ms)", language: "Settings"),
                    .init(text: "Studio voice: Chatterbox Hindi Female / Male", language: "Settings")
                ],
                actionTitle: "Open Voice Settings",
                action: { navigate("settings") }
            ),
            .init(
                category: "Voice",
                title: "Floating Bubble Controls",
                subtitle: "Quick access from anywhere on your Mac.",
                icon: "circle.circle.fill",
                tint: .purple,
                steps: [
                    "Single click bubble → open or close Chat.",
                    "Double click bubble → Rewrite selected text.",
                    "Right-click / Hold → quick actions menu; drag to reposition."
                ],
                examples: [
                    .init(text: "\(chatKey) → toggle Chat", language: "Shortcut"),
                    .init(text: "\(rewriteKey) → Rewrite selection", language: "Shortcut")
                ],
                actionTitle: "Open Settings",
                action: { navigate("settings") }
            ),

            // Live Mac
            .init(
                category: "Live Mac",
                title: "System Settings & Hardware Controls",
                subtitle: "Instant execution with zero LLM wait for volume, brightness, Wi-Fi, Bluetooth, dark mode, wallpaper, lock, sleep, and shutdown.",
                icon: "slider.horizontal.3",
                tint: .blue,
                steps: [
                    "Speak or type the command directly in Chat.",
                    "Risky actions (Bluetooth off, Wi-Fi off, Lock, Shutdown, Sleep, Force Quit) always ask for confirmation."
                ],
                examples: [
                    .init(text: "Bluetooth off करो", language: "Hinglish"),
                    .init(text: "dark mode on करो", language: "Hinglish"),
                    .init(text: "volume 40% / brightness 60% करो", language: "Hinglish"),
                    .init(text: "Wi-Fi चालू करो", language: "Hindi"),
                    .init(text: "Set a space wallpaper", language: "English")
                ],
                actionTitle: "Mac Manage",
                action: { navigate("settings") }
            ),
            .init(
                category: "Live Mac",
                title: "Live Cursor Follow & Desktop Shortcuts",
                subtitle: "In Drive mode, the real pointer glides inside a soft cyan/indigo halo ring to each target control. Double-press Esc or move your mouse to stop immediately.",
                icon: "cursorarrow.click.2",
                tint: .blue,
                steps: [
                    "Go to Mac Manage → Desktop control → choose Drive mode.",
                    "Speak any scroll, tab, window, or editing command.",
                    "For complex UI clicks, MacPulse uses Screen + Accessibility to locate and act."
                ],
                examples: [
                    .init(text: "scroll down / नीचे स्क्रॉल करो", language: "Both"),
                    .init(text: "new tab / नया टैब खोलो", language: "Both"),
                    .init(text: "refresh page / Spotlight खोलो", language: "Both"),
                    .init(text: "minimize window / fullscreen / undo / copy / paste", language: "English")
                ],
                actionTitle: "Desktop Settings",
                action: { navigate("settings") }
            ),

            // Apps & Web
            .init(
                category: "Apps & Web",
                title: "Calendar Events + MacPulse Voice Reminder",
                subtitle: "Adds the event to macOS Calendar, opens Calendar to show it, and schedules a matching MacPulse voice reminder so it announces on time.",
                icon: "calendar.badge.plus",
                tint: .teal,
                steps: [
                    "Say the event title, day, and time.",
                    "Review and click Add Event in the confirmation dialog.",
                    "MacPulse adds it to Calendar and Reminders automatically."
                ],
                examples: [
                    .init(text: "Add a Calendar event for Design Review tomorrow at 11 AM", language: "English"),
                    .init(text: "कल शाम 5 बजे doctor appointment calendar में add करो", language: "Hinglish")
                ],
                actionTitle: "Open Reminders",
                action: { navigate("reminders") }
            ),
            .init(
                category: "Apps & Web",
                title: "Messages & Mail Replies (Confirm Before Send)",
                subtitle: "Drafts replies in Mail or sends iMessages/SMS in Messages — always shows a confirmation preview before sending.",
                icon: "bubble.left.and.text.bubble.right.fill",
                tint: .teal,
                steps: [
                    "Say who to message/email and what to say.",
                    "Check recipient and wording in the confirmation prompt.",
                    "Click Send Message / Allow Once, or Cancel."
                ],
                examples: [
                    .init(text: "Send a message to Rahul saying I'll be 10 minutes late", language: "English"),
                    .init(text: "Draft an email to team@example.com about tomorrow's release", language: "English")
                ],
                actionTitle: "Open Chat",
                action: { environment.floatingPanel.showChat(environment: environment) }
            ),
            .init(
                category: "Apps & Web",
                title: "YouTube Direct Play & Multi-Step Web Workflows",
                subtitle: "Searches YouTube and opens the matching video directly. Multi-step workflows run in order using the stronger local Ollama model (qwen2.5vl:7b).",
                icon: "play.rectangle.fill",
                tint: .red,
                steps: [
                    "Ask for what you want to watch — MacPulse jumps straight to the video.",
                    "Or combine browser, search, copy, and social draft steps in one sentence."
                ],
                examples: [
                    .init(text: "Play lo-fi coding music on YouTube", language: "English"),
                    .init(text: "YouTube पर trending tech news चलाओ", language: "Hinglish"),
                    .init(text: "Safari open करो और YouTube पर SwiftUI tutorials search करो", language: "Hinglish")
                ],
                actionTitle: "Open Chat",
                action: { environment.floatingPanel.showChat(environment: environment) }
            ),
            .init(
                category: "Apps & Web",
                title: "Finder File Organize & Move",
                subtitle: "Move selected Finder files into Desktop, Documents, Downloads, Pictures, Music, Movies, or any folder path.",
                icon: "folder.fill.badge.plus",
                tint: .cyan,
                steps: [
                    "Select files in Finder.",
                    "Say which folder they should move to.",
                    "Confirm in the popup — MacPulse moves them and reveals them."
                ],
                examples: [
                    .init(text: "Move selected files to Documents", language: "English"),
                    .init(text: "Selected files को Downloads में move करो", language: "Hinglish")
                ],
                actionTitle: nil,
                action: nil
            ),

            // Screen AI
            .init(
                category: "Screen AI",
                title: "Screenshot Editor, Overlays & Area Capture",
                subtitle: "Capture the full screen or drag any region, draw arrows/boxes/text overlays, blur, crop, copy, or send straight to Screen AI.",
                icon: "camera.viewfinder",
                tint: .purple,
                steps: [
                    "Say 'edit screenshot' (\(shotKey)) or 'area screenshot' (\(areaKey)).",
                    "Annotate with arrows, shapes, highlights, or text.",
                    "Copy, save, or click Screen AI to analyze it."
                ],
                examples: [
                    .init(text: "edit screenshot", language: "Voice / Chat"),
                    .init(text: "area screenshot", language: "Voice / Chat"),
                    .init(text: "screenshot लो", language: "Hinglish")
                ],
                actionTitle: "Take & Edit Screenshot",
                action: {
                    Task { @MainActor in
                        _ = await MacPulseTools.runMacPulseAction("screenshot_edit", env: environment)
                    }
                }
            ),
            .init(
                category: "Screen AI",
                title: "Layout Review & UI Concept Regeneration",
                subtitle: "Send any screenshot or live window to Screen AI to inspect spacing/hierarchy issues or generate a fresh UI concept image.",
                icon: "sparkles.tv.fill",
                tint: .purple,
                steps: [
                    "Open Screen AI from Dashboard or say 'open screen ai'.",
                    "Pick a screen/window or attach a screenshot.",
                    "Run Review Layout or type an instruction to regenerate."
                ],
                examples: [
                    .init(text: "open screen ai", language: "Voice / Chat"),
                    .init(text: "review my screen", language: "English"),
                    .init(text: "Create a cleaner dark-mode layout concept for this screen", language: "English")
                ],
                actionTitle: "Open Screen AI",
                action: { navigate("screen") }
            ),

            // MacPulse Tools
            .init(
                category: "Screen AI",
                title: "Screen Q&A + Instant Explain (One-Click Fix Copy)",
                subtitle: "Asks about the active window error or your selected code/text, explains root cause in Hindi/Hinglish/English, and offers a 'Copy fix' chip.",
                icon: "questionmark.bubble.fill",
                tint: .purple,
                steps: [
                    "Select code/text (or keep the error window open).",
                    "Ask what the error means or how to fix it.",
                    "Click the 'Copy fix' chip in Chat to copy the suggested fix."
                ],
                examples: [
                    .init(text: "What's this error on screen?", language: "English"),
                    .init(text: "Explain this selected code", language: "English"),
                    .init(text: "इस screen का error समझाओ", language: "Hinglish")
                ],
                actionTitle: "Open Chat",
                action: { environment.floatingPanel.showChat(environment: environment) }
            ),
            .init(
                category: "Apps & Web",
                title: "Live Web / Page Summarizer",
                subtitle: "Reads the active Safari/Chrome tab via BrowserPageReader and speaks 3–5 concise bullet points aloud.",
                icon: "doc.plaintext.fill",
                tint: .blue,
                steps: [
                    "Open any article, docs, or webpage in Safari or Chrome.",
                    "Ask MacPulse to summarize the page.",
                    "Read and hear 3–5 short Hinglish bullet points."
                ],
                examples: [
                    .init(text: "Is page ko summarize karo", language: "Hinglish"),
                    .init(text: "Summarize this webpage", language: "English")
                ],
                actionTitle: "Open Chat",
                action: { environment.floatingPanel.showChat(environment: environment) }
            ),
            .init(
                category: "Apps & Web",
                title: "Apple Notes, Quick Capture & Shopping List",
                subtitle: "Create and search Apple Notes by voice — or read a product right off your screen, save it to 'Shopping List', and add a MacPulse reminder.",
                icon: "note.text.badge.plus",
                tint: .orange,
                steps: [
                    "Say 'Note banao: ...' to save straight into Apple Notes.",
                    "Say 'Search notes for ...' to find past notes by voice.",
                    "On a shopping page, ask to add the screen product to Shopping List + reminder."
                ],
                examples: [
                    .init(text: "Note banao: buy SSD for Mac", language: "Hinglish"),
                    .init(text: "Search notes for SSD", language: "English"),
                    .init(text: "Check screen and add product to shopping list and add reminder", language: "English")
                ],
                actionTitle: "Open Reminders",
                action: { navigate("reminders") }
            ),
            .init(
                category: "MacPulse Tools",
                title: "Instant Translate / Rewrite Clipboard",
                subtitle: "Rewrites or translates whatever is currently on your clipboard — copies it back automatically and can paste straight into your app.",
                icon: "character.bubble.fill",
                tint: .teal,
                steps: [
                    "Copy any text to your clipboard.",
                    "Ask to rewrite tone or translate (optionally add 'paste karo').",
                    "MacPulse updates your clipboard and pastes if asked."
                ],
                examples: [
                    .init(text: "Clipboard ko professional English mein rewrite karke paste karo", language: "Hinglish"),
                    .init(text: "Translate clipboard to Hindi", language: "English"),
                    .init(text: "Fix grammar in clipboard", language: "English")
                ],
                actionTitle: "Open Clipper",
                action: { navigate("clipper") }
            ),
            .init(
                category: "MacPulse Tools",
                title: "Clipboard Search & Auto-Copy (Clipper)",
                subtitle: "Search your saved clipboard history by keyword or source app and copy the matching item right back — straight from voice or chat.",
                icon: "clipboard.fill",
                tint: .pink,
                steps: [
                    "Enable Clipper in Dashboard or Settings (or press \(clipKey)).",
                    "Ask voice/chat to search and copy any past item.",
                    "Or say 'open clipboard' to browse and pin items."
                ],
                examples: [
                    .init(text: "Search clipboard for invoice and copy it", language: "English"),
                    .init(text: "open clipboard", language: "Voice / Chat"),
                    .init(text: "क्लिपबोर्ड खोलो", language: "Hindi")
                ],
                actionTitle: "Open Clipper",
                action: { navigate("clipper") }
            ),
            .init(
                category: "MacPulse Tools",
                title: "Mac Clear (Storage, Large Files & Duplicates)",
                subtitle: "Find stale dev dependencies, oversized files, caches, and exact duplicates — review everything safely before moving to Trash.",
                icon: "internaldrive.fill",
                tint: .blue,
                steps: [
                    "Say 'open mac clear' or click Mac Clear on Dashboard.",
                    "Scan apps, caches, large files, or a dev folder.",
                    "Pin/exclude items you want to keep, then clean safely."
                ],
                examples: [
                    .init(text: "open mac clear", language: "Voice / Chat"),
                    .init(text: "मैक क्लियर खोलो", language: "Hindi"),
                    .init(text: "Uninstall [app name]", language: "English")
                ],
                actionTitle: "Open Mac Clear",
                action: { navigate("storage") }
            ),
            .init(
                category: "MacPulse Tools",
                title: "Rewrite Selected Text",
                subtitle: "Polish grammar, shorten, rewrite tone, generate quick replies, or apply a custom instruction on text selected in any app.",
                icon: "wand.and.stars",
                tint: .teal,
                steps: [
                    "Highlight text in Mail, Slack, Notes, or browser.",
                    "Press \(rewriteKey), double-click the bubble, or say 'open rewrite'.",
                    "Pick a style preset or custom prompt, then replace or copy."
                ],
                examples: [
                    .init(text: "open rewrite", language: "Voice / Chat"),
                    .init(text: rewriteKey, language: "Shortcut")
                ],
                actionTitle: "Open Rewrite",
                action: { environment.floatingPanel.rewriteSelection(environment: environment) }
            ),
            .init(
                category: "MacPulse Tools",
                title: "Reminders & Local Ollama Models",
                subtitle: "Schedule repeating breaks or one-time spoken reminders, and manage local Ollama models & disk usage offline.",
                icon: "bell.badge.fill",
                tint: .orange,
                steps: [
                    "Say 'open reminders' to configure quiet hours and spoken nudges.",
                    "Say 'open models' to inspect, load/unload, or remove local Ollama models."
                ],
                examples: [
                    .init(text: "open reminders", language: "Voice / Chat"),
                    .init(text: "open models", language: "Voice / Chat"),
                    .init(text: "open dashboard", language: "Voice / Chat")
                ],
                actionTitle: "Open Reminders",
                action: { navigate("reminders") }
            )
        ]
    }

    private var filteredBanners: [SectionBanner] {
        banners.filter { banner in
            (selectedCategory == "All" || selectedCategory == banner.id)
                && !featuresFor(banner.id).isEmpty
        }
    }

    private func featuresFor(_ category: String) -> [FeatureCard] {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return features.filter { card in
            guard card.category == category else { return false }
            guard !q.isEmpty else { return true }
            let haystack = ([card.title, card.subtitle, card.category] + card.steps + card.examples.map(\.text))
                .joined(separator: " ")
                .lowercased()
            return haystack.contains(q)
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                heroHeader
                categoryBar

                ForEach(filteredBanners) { banner in
                    VStack(alignment: .leading, spacing: 14) {
                        sectionBannerCard(banner)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 320), spacing: 14, alignment: .top)], spacing: 14) {
                            ForEach(featuresFor(banner.id)) { card in
                                featureCardView(card)
                            }
                        }
                    }
                }

                shortcutsCard
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background { WorkspaceBackdrop() }
    }

    private var heroHeader: some View {
        HStack(alignment: .center, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text("Everything MacPulse Can Do")
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                Text("Voice commands, live Mac actions, Calendar, Messages, YouTube, Finder, Screen AI, Clipper, Mac Clear & Rewrite — click any example to copy it.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(.indigo)
                TextField("Search features or examples…", text: $search)
                    .textFieldStyle(.plain)
                    .workspaceInput()
                if !search.isEmpty {
                    Button { search = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain)
                        .pointerCursor()
                }
            }
            .padding(10)
            .frame(width: 270)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.indigo.opacity(0.22)))
        }
        .padding(20)
        .background(
            LinearGradient(colors: [.indigo.opacity(0.14), .purple.opacity(0.10), .blue.opacity(0.08)],
                           startPoint: .topLeading, endPoint: .bottomTrailing),
            in: RoundedRectangle(cornerRadius: 20)
        )
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(.indigo.opacity(0.14)))
    }

    private var categoryBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(categories, id: \.self) { category in
                    let active = selectedCategory == category
                    Button { selectedCategory = category } label: {
                        Text(category)
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .foregroundStyle(active ? .white : .primary)
                            .background(active ? Color.indigo : Color.secondary.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .pointerCursor()
                }
            }
        }
    }

    private func sectionBannerCard(_ banner: SectionBanner) -> some View {
        HStack(spacing: 18) {
            bannerImage(banner)
                .frame(width: 220, height: 124)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(banner.tint.opacity(0.22)))
            VStack(alignment: .leading, spacing: 6) {
                Text(banner.title)
                    .font(.system(.title2, design: .rounded).bold())
                Text(banner.subtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .modifier(GlassCard(tint: banner.tint))
    }

    @ViewBuilder
    private func bannerImage(_ banner: SectionBanner) -> some View {
        if let url = Bundle.main.url(forResource: banner.imageName, withExtension: "png", subdirectory: "Explain"),
           let image = NSImage(contentsOf: url) {
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
        } else {
            ExplainSectionVisual(sectionID: banner.id, tint: banner.tint)
        }
    }

    private func featureCardView(_ card: FeatureCard) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: card.icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 36, height: 36)
                    .background(
                        LinearGradient(colors: [card.tint.opacity(0.75), card.tint], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 10)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    Text(card.title).font(.headline)
                    Text(card.category).font(.caption).foregroundStyle(card.tint)
                }
            }

            Text(card.subtitle)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 4) {
                Text("HOW TO USE").font(.caption2.bold()).tracking(0.8).foregroundStyle(.secondary)
                ForEach(Array(card.steps.enumerated()), id: \.offset) { idx, step in
                    HStack(alignment: .top, spacing: 6) {
                        Text("\(idx + 1).").font(.caption.bold()).foregroundStyle(card.tint)
                        Text(step).font(.caption).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("TRY SAYING / TYPING").font(.caption2.bold()).tracking(0.8).foregroundStyle(.secondary)
                ForEach(card.examples) { ex in
                    let isCopied = copiedExample == ex.text
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(ex.text, forType: .string)
                        copiedExample = ex.text
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(1.5))
                            if copiedExample == ex.text { copiedExample = nil }
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Text("“\(ex.text)”")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 4)
                            Text(isCopied ? "Copied!" : ex.language)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(isCopied ? .green : .secondary)
                            Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                                .font(.caption2)
                                .foregroundStyle(isCopied ? .green : card.tint)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(card.tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                    }
                    .buttonStyle(.plain)
                    .pointerCursor()
                    .help("Click to copy example")
                }
            }

            if let actionTitle = card.actionTitle, let action = card.action {
                Spacer(minLength: 0)
                Button(actionTitle, action: action)
                    .buttonStyle(PremiumButtonStyle(prominent: false))
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(GlassCard(tint: card.tint))
    }

    private var shortcutsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Global Shortcuts & Safety", systemImage: "keyboard.fill")
                .font(.title3.bold())
                .foregroundStyle(.indigo)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 230), spacing: 10)], spacing: 10) {
                ForEach(ShortcutAction.allCases, id: \.rawValue) { action in
                    HStack {
                        Text(action.title).font(.caption.weight(.semibold))
                        Spacer()
                        Text(environment.voice.binding(for: action).display)
                            .font(.caption.monospaced())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                    }
                    .padding(10)
                    .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                }
                HStack {
                    Text("Stop active desktop task").font(.caption.weight(.semibold))
                    Spacer()
                    Text("Esc × 2 (or move mouse)")
                        .font(.caption.monospaced())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 6))
                }
                .padding(10)
                .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(18)
        .modifier(GlassCard(tint: .indigo))
    }
}

private struct ExplainSectionVisual: View {
    let sectionID: String
    let tint: Color

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [tint.opacity(0.28), tint.opacity(0.10), Color.indigo.opacity(0.12)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            switch sectionID {
            case "Voice":
                VStack(spacing: 8) {
                    ZStack {
                        Circle().stroke(tint.opacity(0.25), lineWidth: 2).frame(width: 68, height: 68)
                        Circle().stroke(Color.cyan.opacity(0.4), lineWidth: 2).frame(width: 50, height: 50)
                        Circle().fill(LinearGradient(colors: [.purple, .indigo], startPoint: .topLeading, endPoint: .bottomTrailing))
                            .frame(width: 36, height: 36)
                        Image(systemName: "mic.fill").font(.system(size: 16, weight: .bold)).foregroundStyle(.white)
                    }
                    HStack(spacing: 3) {
                        ForEach([8, 14, 20, 12, 18, 22, 10, 16, 8], id: \.self) { h in
                            Capsule().fill(tint.opacity(0.75)).frame(width: 4, height: CGFloat(h))
                        }
                    }
                    Text("HI · EN · Hinglish · ~0.6s")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.regularMaterial, in: Capsule())
                }
            case "Live Mac":
                ZStack {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(.regularMaterial)
                        .frame(width: 178, height: 92)
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.35)))
                    VStack(spacing: 8) {
                        HStack(spacing: 10) {
                            Image(systemName: "wifi").foregroundStyle(.blue)
                            Image(systemName: "antenna.radiowaves.left.and.right").foregroundStyle(.indigo)
                            Image(systemName: "moon.fill").foregroundStyle(.purple)
                            Image(systemName: "speaker.wave.2.fill").foregroundStyle(.teal)
                        }.font(.system(size: 15))
                        RoundedRectangle(cornerRadius: 4).fill(Color.blue.opacity(0.25)).frame(width: 120, height: 6)
                            .overlay(alignment: .leading) {
                                RoundedRectangle(cornerRadius: 4).fill(Color.blue).frame(width: 72, height: 6)
                            }
                    }
                    ZStack {
                        Circle().stroke(Color.cyan, lineWidth: 2).frame(width: 30, height: 30)
                        Circle().fill(Color.indigo.opacity(0.22)).frame(width: 30, height: 30)
                        Image(systemName: "cursorarrow").font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.primary).offset(x: 4, y: 5)
                    }.offset(x: 44, y: 20)
                }
            case "Apps & Web":
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        miniTile("calendar", .teal, "Event")
                        miniTile("bubble.left.fill", .green, "Msg")
                        miniTile("play.fill", .red, "Video")
                    }
                    HStack(spacing: 10) {
                        miniTile("envelope.fill", .blue, "Mail")
                        miniTile("folder.fill", .cyan, "Files")
                        miniTile("safari.fill", .indigo, "Web")
                    }
                }
            case "Screen AI":
                ZStack {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(.regularMaterial)
                        .frame(width: 176, height: 92)
                    RoundedRectangle(cornerRadius: 6)
                        .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                        .foregroundStyle(.purple)
                        .frame(width: 82, height: 48)
                        .offset(x: -24, y: -6)
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(.indigo)
                        .offset(x: 24, y: -4)
                    HStack(spacing: 5) {
                        Circle().fill(.red).frame(width: 8, height: 8)
                        Circle().fill(.orange).frame(width: 8, height: 8)
                        Circle().fill(.green).frame(width: 8, height: 8)
                        Circle().fill(.purple).frame(width: 8, height: 8)
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(.thinMaterial, in: Capsule())
                    .offset(x: 28, y: 26)
                }
            default:
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        miniTile("internaldrive.fill", .blue, "Clear")
                        miniTile("clipboard.fill", .pink, "Clips")
                    }
                    HStack(spacing: 10) {
                        miniTile("wand.and.stars", .teal, "Rewrite")
                        miniTile("bell.badge.fill", .orange, "Alerts")
                    }
                }
            }
        }
    }

    private func miniTile(_ icon: String, _ color: Color, _ label: String) -> some View {
        VStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(color.gradient, in: RoundedRectangle(cornerRadius: 8))
            Text(label)
                .font(.system(size: 8.5, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary.opacity(0.8))
        }
        .frame(width: 46)
    }
}
