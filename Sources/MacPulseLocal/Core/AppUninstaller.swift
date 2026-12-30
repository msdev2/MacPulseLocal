import AppKit
import SwiftUI
import UniformTypeIdentifiers

@MainActor
enum AppUninstaller {
    struct Plan {
        let app: URL
        let id: String
        let userFiles: [URL]
        let systemFiles: [URL]
    }

    static func applications() -> [URL] {
        let home = FileManager.default.homeDirectoryForCurrentUser
        return [URL(fileURLWithPath: "/Applications"), home.appending(path: "Applications")]
            .flatMap { (try? FileManager.default.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
            .filter { $0.pathExtension.lowercased() == "app" && Bundle(url: $0)?.bundleIdentifier != nil }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    static func plan(for url: URL) -> Plan? {
        let app = url.standardizedFileURL
        let home = FileManager.default.homeDirectoryForCurrentUser
        let roots = ["/Applications", home.appending(path: "Applications").path]
        guard app.pathExtension.lowercased() == "app", app.resolvingSymlinksInPath().path == app.path,
              roots.contains(app.deletingLastPathComponent().path),
              let id = Bundle(url: app)?.bundleIdentifier,
              id.range(of: #"^[A-Za-z0-9][A-Za-z0-9.-]+$"#, options: .regularExpression) != nil,
              id != Bundle.main.bundleIdentifier,
              !id.hasPrefix("com.apple.") else { return nil }
        let userRoot = home.appending(path: "Library")
        let name = app.deletingPathExtension().lastPathComponent
        var userNames = ["Application Support/\(id)", "Caches/\(id)", "Preferences/\(id).plist",
                         "Saved Application State/\(id).savedState", "Containers/\(id)",
                         "Logs/\(id)", "HTTPStorages/\(id)", "WebKit/\(id)",
                         "LaunchAgents/\(id).plist", "Cookies/\(id).binarycookies"]
        if name.count >= 4 && !name.contains("/") && name != id {
            userNames += ["Application Support/\(name)", "Caches/\(name)", "Logs/\(name)"]
        }
        userNames.append("Application Scripts/\(id)")
        let byHost = userRoot.appending(path: "Preferences/ByHost")
        let hostFiles = ((try? FileManager.default.contentsOfDirectory(at: byHost, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasPrefix(id + ".") && $0.pathExtension == "plist" }
            .map { "Preferences/ByHost/" + $0.lastPathComponent }
        userNames += hostFiles
        let systemRoot = URL(fileURLWithPath: "/Library")
        let systemNames = ["Application Support/\(id)", "Caches/\(id)", "Preferences/\(id).plist",
                           "Logs/\(id)", "LaunchAgents/\(id).plist", "LaunchDaemons/\(id).plist",
                           "PrivilegedHelperTools/\(id)"]
        func existing(_ root: URL, _ names: [String]) -> [URL] {
            names.map { root.appending(path: $0) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        }
        return Plan(app: app, id: id, userFiles: existing(userRoot, userNames), systemFiles: existing(systemRoot, systemNames))
    }

    private static func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    private static func appleString(_ s: String) -> String {
        "\"" + s.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: "\\n") + "\""
    }

    static func chooseAndUninstall(suggested name: String?) async -> String {
        let apps = applications().filter { plan(for: $0) != nil }
        guard !apps.isEmpty else { return "No removable apps found." }
        let names = apps.map { $0.deletingPathExtension().lastPathComponent }
        let related = InstalledApps.relatedNames(to: name ?? "", candidates: names)
        let popup = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 340, height: 28), pullsDown: false)
        popup.addItem(withTitle: "Select an app…")
        if !related.isEmpty {
            popup.menu?.addItem(NSMenuItem.separator())
            for title in related { popup.addItem(withTitle: title) }
        }
        let others = names.filter { !related.contains($0) }
        if !others.isEmpty {
            popup.menu?.addItem(NSMenuItem.separator())
            for title in others { popup.addItem(withTitle: title) }
        }
        let alert = NSAlert()
        alert.messageText = "Which app should be uninstalled?"
        alert.informativeText = name?.isEmpty == false
            ? "Could not match ‘\(name ?? "")’ exactly. Choose the intended app."
            : "Select an installed app to review its removal."
        alert.accessoryView = popup
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Review uninstall")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertSecondButtonReturn,
              let title = popup.titleOfSelectedItem, let index = names.firstIndex(of: title) else {
            return "Uninstall cancelled."
        }
        return await uninstall(apps[index])
    }

    private static func permissionDenied(_ error: Error) -> Bool {
        var current: NSError? = error as NSError
        for _ in 0..<5 {
            guard let e = current else { break }
            if (e.domain == NSCocoaErrorDomain && [NSFileWriteNoPermissionError, NSFileReadNoPermissionError].contains(e.code))
                || (e.domain == NSPOSIXErrorDomain && [Int(EACCES), Int(EPERM)].contains(e.code)) { return true }
            current = e.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }

    private static func moveAppWithAdmin(_ app: URL) -> String? {
        // Move into a unique, recoverable Trash folder after macOS authorizes it.
        let folder = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".Trash")
            .appending(path: "MacPulse Uninstall " + UUID().uuidString)
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        catch { return "Could not create Trash folder: " + error.localizedDescription }
        let destination = folder.appending(path: app.lastPathComponent)
        let command = "/bin/mv " + quoted(app.path) + " " + quoted(destination.path)
        guard let script = NSAppleScript(source: "do shell script " + appleString(command) + " with administrator privileges") else {
            try? FileManager.default.removeItem(at: folder)
            return "Could not request administrator permission."
        }
        var error: NSDictionary?
        _ = script.executeAndReturnError(&error)
        if error != nil || FileManager.default.fileExists(atPath: app.path) {
            try? FileManager.default.removeItem(at: folder)
            return "Administrator approval was cancelled or the app could not be moved."
        }
        return nil
    }

    static func uninstall(_ url: URL) async -> String {
        guard let plan = plan(for: url) else { return "This app is protected or outside the supported application folders." }
        let alert = NSAlert()
        alert.messageText = "Uninstall \(url.deletingPathExtension().lastPathComponent)?"
        alert.informativeText = "Move the app and the listed files to Trash. Application Support may contain app data. System-wide files may require administrator approval."
        let paths = ([plan.app] + plan.userFiles + plan.systemFiles).map(\.path).joined(separator: "\n")
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 470, height: 170))
        let text = NSTextView(frame: NSRect(x: 0, y: 0, width: 450, height: 170))
        text.string = paths; text.isEditable = false; text.isSelectable = true
        text.font = .monospacedSystemFont(ofSize: 11, weight: .regular)
        text.textContainerInset = NSSize(width: 6, height: 6)
        scroll.documentView = text; scroll.hasVerticalScroller = true; scroll.borderType = .bezelBorder
        alert.accessoryView = scroll
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Move to Trash")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertSecondButtonReturn else { return "Uninstall cancelled." }
        let running = NSWorkspace.shared.runningApplications.filter { $0.bundleIdentifier == plan.id && !$0.isTerminated }
        for app in running { _ = app.terminate() }
        for _ in 0..<30 {
            if running.allSatisfy(\.isTerminated) { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard running.allSatisfy(\.isTerminated) else { return "Quit the app first; it is still running." }
        do { try FileManager.default.trashItem(at: plan.app, resultingItemURL: nil) }
        catch {
            guard permissionDenied(error) else { return "Could not move the app to Trash: " + error.localizedDescription }
            if let failure = moveAppWithAdmin(plan.app) { return failure }
        }
        var failed: [String] = []
        for file in plan.userFiles {
            do { try FileManager.default.trashItem(at: file, resultingItemURL: nil) }
            catch { failed.append(file.path) }
        }
        if !plan.systemFiles.isEmpty {
            do {
                let trash = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".Trash")
                    .appending(path: "MacPulse Uninstall " + UUID().uuidString)
                try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
                let commands = plan.systemFiles.enumerated().map { i, file in
                    "/bin/mv -n " + quoted(file.path) + " " + quoted(trash.appending(path: "\(i)-" + file.lastPathComponent).path)
                }.joined(separator: " && ")
                let script = NSAppleScript(source: "do shell script " + appleString(commands) + " with administrator privileges")
                var error: NSDictionary?
                _ = script?.executeAndReturnError(&error)
                if script == nil || error != nil { failed += plan.systemFiles.map(\.path) }
            } catch { failed += plan.systemFiles.map(\.path) }
        }
        let result = "\(url.deletingPathExtension().lastPathComponent) moved to Trash."
        return failed.isEmpty ? result : result + " Some related files could not be moved: " + failed.joined(separator: ", ")
    }
}

struct AppUninstallSheet: View {
    let close: () -> Void
    let finished: (String) -> Void
    @State private var apps = AppUninstaller.applications()
    @State private var search = ""
    @State private var busy = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Uninstall applications", systemImage: "app.badge").font(.system(.title2, design: .rounded).bold())
            TextField("Search installed apps", text: $search).textFieldStyle(.roundedBorder)
            ScrollView {
                LazyVStack(spacing: 5) {
                    ForEach(apps.filter { search.isEmpty || $0.lastPathComponent.localizedCaseInsensitiveContains(search) }, id: \.self) { app in
                        HStack {
                            Image(nsImage: NSWorkspace.shared.icon(forFile: app.path)).resizable().frame(width: 30, height: 30)
                            Text(app.deletingPathExtension().lastPathComponent)
                            Spacer()
                            Button { NSWorkspace.shared.activateFileViewerSelecting([app]) } label: { Image(systemName: "folder") }.help("Show in Finder")
                            Button("Uninstall") {
                                busy = true
                                Task { @MainActor in
                                    let message = await AppUninstaller.uninstall(app)
                                    busy = false; apps = AppUninstaller.applications(); finished(message)
                                }
                            }.disabled(busy || AppUninstaller.plan(for: app) == nil)
                        }.padding(8).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9))
                    }
                }
            }
            HStack {
                Button("Choose app…") {
                    let picker = NSOpenPanel()
                    picker.allowedContentTypes = [.applicationBundle]
                    picker.canChooseDirectories = false
                    if picker.runModal() == .OK, let url = picker.url, !apps.contains(url) { apps.append(url) }
                }
                Spacer()
                Button("Done", action: close).keyboardShortcut(.cancelAction)
            }
        }.padding(20).frame(width: 570, height: 500)
    }
}
