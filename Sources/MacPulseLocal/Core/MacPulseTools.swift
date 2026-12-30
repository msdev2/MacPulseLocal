import AppKit
import Foundation

/// High-level local actions callable from both voice and chat:
/// Calendar + MacPulse reminder, Messages (confirm before send), YouTube direct play,
/// Finder move/organize (confirm before move), and MacPulse internal tools
/// (Clipboard search/copy, Mac Clear, Screen AI, Screenshot Editor, Rewrite, etc.).
@MainActor
enum MacPulseTools {
    private static func confirm(title: String, detail: String, allowLabel: String = "Allow Once") -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = String(detail.prefix(2500))
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: allowLabel)
        NSApp.activate(ignoringOtherApps: true)
        AgentSession.shared.confirming = true
        defer { AgentSession.shared.confirming = false }
        return alert.runModal() == .alertSecondButtonReturn && !Task.isCancelled
    }

    private static func runAppleScript(_ source: String, args: [String] = []) async -> (ok: Bool, output: String) {
        await Task.detached(priority: .userInitiated) {
            let process = Process()
            let stdout = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", source] + args
            process.standardOutput = stdout
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                let data = stdout.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                return (process.terminationStatus == 0, text)
            } catch {
                return (false, error.localizedDescription)
            }
        }.value
    }

    // MARK: - YouTube Search & Open Top Matching Video

    static func playYouTube(query: String, browserURL: URL? = nil) async -> (message: String, completed: Bool) {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let searchURL = WebDestinations.searchURL(for: trimmed, site: "youtube") else {
            return ("YouTube पर क्या search करना है, बताइए।", false)
        }
        let targetURL = await BrowserPageReader.youtubeSearchVideoURL(from: searchURL) ?? searchURL
        let opened = await WebDestinations.open(targetURL, browserURL: browserURL)
        let ok = opened == "Website browser mein open kar di hai."
        if !ok { return (opened, false) }
        if targetURL.path == "/watch" {
            return ("YouTube पर '\(trimmed)' का वीडियो चला दिया है।", true)
        }
        return ("YouTube पर '\(trimmed)' के search results खोल दिए हैं।", true)
    }

    // MARK: - Calendar Event + MacPulse Reminder Announcement

    static func addCalendarEvent(
        title: String,
        date: Date,
        durationMinutes: Int = 30,
        notes: String = "",
        reminders: ReminderService
    ) async -> (message: String, completed: Bool) {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty else {
            return ("Calendar event का नाम बताइए।", false)
        }
        let endDate = date.addingTimeInterval(TimeInterval(max(10, durationMinutes) * 60))
        let displayDate = date.formatted(date: .abbreviated, time: .shortened)
        guard confirm(
            title: "Calendar event और reminder जोड़ें?",
            detail: "Title: \(cleanTitle)\nTime: \(displayDate)\nDuration: \(max(10, durationMinutes)) min\n\(notes.isEmpty ? "" : "Notes: \(notes)")",
            allowLabel: "Add Event"
        ) else {
            return ("Calendar event रद्द किया गया।", false)
        }

        // 1. Add matching MacPulse reminder so MacPulse announces it on time.
        reminders.add(cleanTitle, at: date)

        // 2. Add to macOS Calendar via AppleScript and open Calendar to show it.
        let iso = ISO8601DateFormatter()
        iso.timeZone = .current
        let cal = Calendar.current
        let s = cal.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let e = cal.dateComponents([.year, .month, .day, .hour, .minute], from: endDate)
        let script = """
        on run argv
          set evTitle to item 1 of argv
          set evNotes to item 2 of argv
          set sy to (item 3 of argv) as integer
          set sm to (item 4 of argv) as integer
          set sd to (item 5 of argv) as integer
          set sh to (item 6 of argv) as integer
          set smin to (item 7 of argv) as integer
          set ey to (item 8 of argv) as integer
          set em to (item 9 of argv) as integer
          set ed to (item 10 of argv) as integer
          set eh to (item 11 of argv) as integer
          set emin to (item 12 of argv) as integer
          set startDate to current date
          set year of startDate to sy
          set month of startDate to sm
          set day of startDate to sd
          set hours of startDate to sh
          set minutes of startDate to smin
          set seconds of startDate to 0
          set endDate to current date
          set year of endDate to ey
          set month of endDate to em
          set day of endDate to ed
          set hours of endDate to eh
          set minutes of endDate to emin
          set seconds of endDate to 0
          tell application "Calendar"
            activate
            set targetCal to first calendar
            make new event at end of events of targetCal with properties {summary:evTitle, description:evNotes, start date:startDate, end date:endDate}
            view calendar at startDate
          end tell
        end run
        """
        let args = [
            cleanTitle, notes,
            "\(s.year ?? 2026)", "\(s.month ?? 1)", "\(s.day ?? 1)", "\(s.hour ?? 9)", "\(s.minute ?? 0)",
            "\(e.year ?? 2026)", "\(e.month ?? 1)", "\(e.day ?? 1)", "\(e.hour ?? 9)", "\(e.minute ?? 30)"
        ]
        let result = await runAppleScript(script, args: args)
        if result.ok {
            return ("Calendar event '\(cleanTitle)' (\(displayDate)) और MacPulse voice reminder जोड़ दिया है।", true)
        }
        return ("MacPulse reminder (\(displayDate)) जोड़ दिया है, पर Calendar में add करने के लिए Automation permission check करें।", true)
    }

    // MARK: - Messages Draft / Send (Always Confirms Before Sending)

    static func sendMessage(recipient: String, body: String) async -> (message: String, completed: Bool) {
        let to = recipient.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !to.isEmpty, !text.isEmpty else {
            return ("Message भेजने के लिए recipient और message दोनों बताइए।", false)
        }
        guard confirm(
            title: "Messages में भेजें?",
            detail: "To: \(to)\n\n\(text)",
            allowLabel: "Send Message"
        ) else {
            return ("Message भेजना रद्द किया गया।", false)
        }
        let script = """
        on run argv
          set targetHandle to item 1 of argv
          set msgBody to item 2 of argv
          tell application "Messages"
            activate
            set targetService to 1st account whose service type = iMessage
            set targetBuddy to participant targetHandle of targetService
            send msgBody to targetBuddy
          end tell
        end run
        """
        let result = await runAppleScript(script, args: [to, text])
        if result.ok {
            return ("Messages में '\(to)' को message भेज दिया है।", true)
        }
        // Fallback: open Messages draft URI so the user can review and send manually.
        if let encoded = to.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           let bodyEnc = text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
           let url = URL(string: "sms:\(encoded)?body=\(bodyEnc)") {
            _ = NSWorkspace.shared.open(url)
        }
        return ("Messages app में draft खोल दिया है। Send बटन दबाकर भेज दें।", true)
    }

    // MARK: - Finder File Move / Organize

    static func resolveFolder(_ destination: String) -> URL? {
        let lower = destination.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let home = FileManager.default.homeDirectoryForCurrentUser
        if lower.contains("desktop") || lower.contains("डेस्कटॉप") { return home.appending(path: "Desktop") }
        if lower.contains("document") || lower.contains("डॉक्यूमेंट") { return home.appending(path: "Documents") }
        if lower.contains("download") || lower.contains("डाउनलोड") { return home.appending(path: "Downloads") }
        if lower.contains("picture") || lower.contains("photo") || lower.contains("इमेज") { return home.appending(path: "Pictures") }
        if lower.contains("music") || lower.contains("म्यूज़िक") { return home.appending(path: "Music") }
        if lower.contains("movie") || lower.contains("video") || lower.contains("वीडियो") { return home.appending(path: "Movies") }
        if lower.hasPrefix("~/") { return home.appending(path: String(destination.dropFirst(2))) }
        if destination.hasPrefix("/") { return URL(fileURLWithPath: destination) }
        return nil
    }

    static func moveSelectedFinderFiles(to destination: String) async -> (message: String, completed: Bool) {
        guard let destFolder = resolveFolder(destination) else {
            return ("Destination folder स्पष्ट नहीं मिला (जैसे Desktop, Documents, Downloads)।", false)
        }
        let getSelectedScript = """
        tell application "Finder"
          set out to ""
          set sel to selection
          repeat with itemRef in sel
            set out to out & POSIX path of (itemRef as alias) & linefeed
          end repeat
          return out
        end tell
        """
        let res = await runAppleScript(getSelectedScript)
        let paths = res.output.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty }
        guard !paths.isEmpty else {
            return ("Finder में कोई file selected नहीं है। पहले files select करें या Finder को सामने रखें।", false)
        }
        let fileNames = paths.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: ", ")
        guard confirm(
            title: "Files को '\(destFolder.lastPathComponent)' में move करें?",
            detail: "Files: \(fileNames)\nDestination: \(destFolder.path)",
            allowLabel: "Move Files"
        ) else {
            return ("Files move करना रद्द किया गया।", false)
        }
        let fm = FileManager.default
        var moved: [URL] = []
        for path in paths {
            let src = URL(fileURLWithPath: path)
            var target = destFolder.appending(path: src.lastPathComponent)
            if fm.fileExists(atPath: target.path) {
                let stem = target.deletingPathExtension().lastPathComponent
                let ext = target.pathExtension
                target = destFolder.appending(path: ext.isEmpty ? "\(stem)-copy" : "\(stem)-copy.\(ext)")
            }
            do {
                try fm.moveItem(at: src, to: target)
                moved.append(target)
            } catch {
                return ("Move fail हुआ (\(src.lastPathComponent)): \(error.localizedDescription)", false)
            }
        }
        NSWorkspace.shared.activateFileViewerSelecting(moved)
        return ("\(moved.count) file(s) को '\(destFolder.lastPathComponent)' में move कर दिया है।", true)
    }

    // MARK: - MacPulse Internal Actions (Clipboard Search, Mac Clear, Screen AI, Editor, Rewrite)

    static func searchAndCopyClipboard(query: String, clipper: ClipboardManager) -> (message: String, completed: Bool) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty {
            AppEnvironment.shared.clipboardPopup.show(clipper)
            return ("Clipboard history खोल दी है।", true)
        }
        guard let match = clipper.records.first(where: { record in
            (record.text?.lowercased().contains(q) == true)
                || (record.sourceApp?.lowercased().contains(q) == true)
                || record.title.lowercased().contains(q)
        }) else {
            AppEnvironment.shared.clipboardPopup.show(clipper)
            return ("Clipboard में '\(query)' से मिलता-जुलता item नहीं मिला। Clipboard history खोल दी है।", false)
        }
        clipper.copy(match)
        let preview = String(match.title.prefix(80))
        return ("Clipboard से copy कर दिया: \(preview)", true)
    }

    static func runMacPulseAction(_ action: String, env: AppEnvironment) async -> (message: String, completed: Bool) {
        switch action {
        case "mac_clear", "storage":
            env.openSection("storage")
            return ("Mac Clear (Storage Cleaner) खोल दिया है।", true)
        case "screen_ai", "screen":
            env.openSection("screen")
            return ("Screen AI workspace खोल दिया है।", true)
        case "screenshot_edit":
            do {
                let image = try await env.integrations.captureCurrentScreenWithScroll()
                let captured = NSImage(cgImage: image, size: .zero)
                env.screenshots.add(captured)
                env.editScreenshot(captured)
                return ("Screenshot लेकर Editor (overlay/draw tools) में खोल दिया है।", true)
            } catch {
                return ("Screenshot capture fail हुआ: \(error.localizedDescription)", false)
            }
        case "area_screenshot":
            env.areaCapture.start(integrations: env.integrations, completion: { image in
                let captured = NSImage(cgImage: image, size: .zero)
                env.screenshots.add(captured)
                env.editScreenshot(captured)
            }, failure: { msg in env.floatingPanel.showNudge(msg) })
            return ("Area screenshot mode चालू है। स्क्रीन पर drag करें।", true)
        case "rewrite":
            env.floatingPanel.rewriteSelection(environment: env)
            return ("Rewrite tool खोल दिया है।", true)
        case "clipboard":
            env.clipboardPopup.show(env.clipper)
            return ("Clipboard history खोल दी है।", true)
        case "reminders":
            env.openSection("reminders")
            return ("Reminders section खोल दिया है।", true)
        case "models":
            env.openSection("models")
            return ("Local AI models section खोल दिया है।", true)
        case "settings":
            env.openSection("settings")
            return ("MacPulse Settings खोल दी हैं।", true)
        case "dashboard":
            env.openSection("dashboard")
            return ("MacPulse Dashboard खोल दिया है।", true)
        default:
            return ("यह MacPulse action स्पष्ट नहीं हुआ।", false)
        }
    }
}
