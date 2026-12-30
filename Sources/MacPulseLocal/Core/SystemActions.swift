import AppKit
import Carbon

@MainActor
enum SystemActions {
    private static func confirm(_ title: String, _ detail: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Allow Once")
        NSApp.activate(ignoringOtherApps: true)
        AgentSession.shared.confirming = true
        defer { AgentSession.shared.confirming = false }
        return alert.runModal() == .alertSecondButtonReturn && !Task.isCancelled
    }

    private static func appleScript(_ source: String) -> Bool {
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else { return false }
        _ = script.executeAndReturnError(&error)
        return error == nil
    }

    private static func tool(_ path: String, _ args: [String]) async -> String? {
        await Task.detached(priority: .userInitiated) {
            let process = Process(), output = Pipe()
            process.executableURL = URL(fileURLWithPath: path)
            process.arguments = args
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                guard process.terminationStatus == 0 else { return nil }
                return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
            } catch { return nil }
        }.value
    }

    private static func installedTool(_ name: String) -> String? {
        ["/opt/homebrew/bin/", "/usr/local/bin/"].map { $0 + name }
            .first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    private static func forceQuit(_ name: String?) -> String {
        let excluded = Set(["com.apple.finder", "com.apple.dock", "com.apple.loginwindow", "com.apple.systemuiserver"])
        let apps = NSWorkspace.shared.runningApplications.filter {
            $0.activationPolicy == .regular && !$0.isTerminated
                && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
                && !excluded.contains($0.bundleIdentifier ?? "")
        }
        let targets: [NSRunningApplication]
        if let name {
            targets = apps.filter { $0.localizedName?.caseInsensitiveCompare(name) == .orderedSame }
            guard targets.count == 1 else { return "वह running ऐप स्पष्ट नहीं मिला।" }
        } else { targets = apps }
        guard !targets.isEmpty else { return "कोई अन्य user app खुला नहीं है।" }
        let names = targets.compactMap(\.localizedName).sorted().joined(separator: ", ")
        guard confirm("Force Quit करें?", "Unsaved काम खो सकता है। ये ऐप तुरंत बंद होंगे:\n\(names)") else {
            return "Force Quit रद्द कर दिया है।"
        }
        let count = targets.filter { $0.forceTerminate() }.count
        return "\(count) ऐप के लिए Force Quit का अनुरोध भेजा है।"
    }

    static func perform(_ action: String, appName: String?, level: Double?, onSuccess: (() -> Void)? = nil) async -> String {
        guard AgentMode.selected != .dryRun && AgentMode.selected != .guide else {
            return "Preview: system action \(action)। कोई बदलाव नहीं किया।"
        }
        switch action {
        case "settings":
            guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.systempreferences") else {
                return "System Settings नहीं मिला।"
            }
            do {
                _ = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
                onSuccess?()
                return "System Settings open हो गया है।"
            } catch { return error.localizedDescription }
        case "close_all": return forceQuit(nil)
        case "force_quit":
            guard let appName, !appName.isEmpty else { return "कौन-सा ऐप Force Quit करना है?" }
            return forceQuit(appName)
        case "wifi_on", "wifi_off":
            if action == "wifi_off", !confirm("Wi-Fi बंद करें?", "Wi-Fi connection टूट सकता है।") { return "Action रद्द किया है।" }
            let path = "/usr/sbin/networksetup"
            guard let ports = await tool(path, ["-listallhardwareports"]) else { return "Wi-Fi hardware नहीं मिला।" }
            let lines = ports.components(separatedBy: .newlines)
            var device: String?
            for i in lines.indices where lines[i].trimmingCharacters(in: .whitespaces) == "Hardware Port: Wi-Fi" && i + 1 < lines.count {
                if lines[i + 1].hasPrefix("Device: ") { device = String(lines[i + 1].dropFirst(8)) }
            }
            guard let device else { return "Wi-Fi device नहीं मिला।" }
            let on = action == "wifi_on"
            guard await tool(path, ["-setairportpower", device, on ? "on" : "off"]) != nil,
                  let state = await tool(path, ["-getairportpower", device]),
                  state.lowercased().hasSuffix(on ? "on" : "off") else { return "Wi-Fi की स्थिति बदल नहीं सकी।" }
            onSuccess?()
            return on ? "Wi-Fi चालू है।" : "Wi-Fi बंद है।"
        case "bluetooth_on", "bluetooth_off":
            guard let path = installedTool("blueutil") else { return "Bluetooth control के लिए blueutil उपलब्ध नहीं है।" }
            if action == "bluetooth_off", !confirm("Bluetooth बंद करें?", "Connected devices disconnect हो सकते हैं।") { return "Action रद्द किया है।" }
            let on = action == "bluetooth_on"
            guard await tool(path, ["--power", on ? "1" : "0"]) != nil,
                  await tool(path, ["--power"]) == (on ? "1" : "0") else { return "Bluetooth की स्थिति बदल नहीं सकी।" }
            onSuccess?()
            return on ? "Bluetooth चालू है।" : "Bluetooth बंद है।"
        case "brightness_set", "brightness_up", "brightness_down":
            guard let path = installedTool("brightness") else { return "Brightness control उपलब्ध नहीं है।" }
            let target: Double
            if action == "brightness_set" {
                guard let level, level.isFinite, (0...100).contains(level) else { return "Brightness का percentage बताइए।" }
                target = level / 100
            } else {
                guard let state = await tool(path, ["-l"]),
                      let range = state.range(of: #"brightness\s+[0-9.]+"#, options: .regularExpression),
                      let current = Double(state[range].split(separator: " ").last ?? "") else {
                    return "Display brightness पढ़ नहीं सका।"
                }
                target = min(1, max(0, current + (action == "brightness_up" ? 0.1 : -0.1)))
            }
            guard await tool(path, [String(format: "%.3f", target)]) != nil else { return "Brightness बदल नहीं सकी।" }
            onSuccess?()
            return "Brightness \(Int((target * 100).rounded()))% करने का अनुरोध दिया है।"
        case "dark", "light":
            let dark = action == "dark"
            guard appleScript("tell application \"System Events\" to tell appearance preferences to set dark mode to \(dark ? "true" : "false")") else {
                return "Appearance बदल नहीं सकी। MacPulse की Automation permission देखें।"
            }
            onSuccess?()
            return dark ? "Dark mode चालू है।" : "Light mode चालू है।"
        case "lock":
            guard confirm("Screen lock करें?", "Mac की screen lock होगी।") else { return "Action रद्द किया है।" }
            guard CGPreflightPostEventAccess() else { return "Screen lock के लिए Accessibility permission चाहिए।" }
            let source = CGEventSource(stateID: .combinedSessionState)
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(kVK_ANSI_Q), keyDown: down) else {
                    return "Lock shortcut भेज नहीं सका।"
                }
                event.flags = [.maskCommand, .maskControl]
                event.post(tap: .cghidEventTap)
            }
            return "Screen lock का अनुरोध भेजा है।"
        case "sleep", "shutdown", "logout":
            let title = action == "sleep" ? "Mac sleep में भेजें?" : action == "shutdown" ? "Mac shut down करें?" : "Log out करें?"
            guard confirm(title, action == "sleep" ? "Mac sleep में जाएगा।" : "खुले ऐप बंद हो सकते हैं। अपना काम save कर लें।") else {
                return "Action रद्द कर दिया है।"
            }
            let command = action == "sleep" ? "sleep" : action == "shutdown" ? "shut down" : "log out"
            guard appleScript("tell application \"System Events\" to \(command)") else {
                return "macOS ने action स्वीकार नहीं किया। System Settings में MacPulse की Automation permission देखें।"
            }
            return "\(title.replacingOccurrences(of: "?", with: "")) का अनुरोध भेजा है।"
        default: return "System action स्पष्ट नहीं है। कृपया फिर बताइए।"
        }
    }
}
