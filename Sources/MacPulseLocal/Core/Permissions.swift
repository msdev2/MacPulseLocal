import AppKit
import ApplicationServices
import AVFoundation
import Darwin
import ScreenCaptureKit

enum DiskAccessStatus {
    case enabled, denied, unknown
}

struct PermissionStatus {
    let accessibility: Bool
    var screenRecording: Bool
    var microphone: Bool = false
    var camera: Bool = false
    var fullDiskAccess: DiskAccessStatus = .unknown
}

final class Permissions {
    func status() -> PermissionStatus {
        PermissionStatus(
            accessibility: AXIsProcessTrusted(),
            screenRecording: CGPreflightScreenCaptureAccess(),
            microphone: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized,
            camera: AVCaptureDevice.authorizationStatus(for: .video) == .authorized,
            fullDiskAccess: diskAccessStatus()
        )
    }

    private func diskAccessStatus() -> DiskAccessStatus {
        // macOS has no public Full Disk Access status API. Opening a protected
        // file without reading it provides a practical access check.
        let home = FileManager.default.homeDirectoryForCurrentUser
        let probes = [
            "Library/Application Support/com.apple.TCC/TCC.db",
            "Library/Safari/History.db",
            "Library/Messages/chat.db"
        ]
        var denied = false
        for probe in probes {
            let result = home.appending(path: probe).path.withCString { path -> Int32 in
                let descriptor = Darwin.open(path, O_RDONLY | O_CLOEXEC)
                if descriptor >= 0 { Darwin.close(descriptor); return 0 }
                return errno
            }
            if result == 0 { return .enabled }
            if result == EACCES || result == EPERM { denied = true }
        }
        return denied ? .denied : .unknown
    }

    func screenAccessAvailable() async -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        guard let content = try? await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true) else {
            return false
        }
        // Without screen access, titles of other applications' windows are redacted.
        let ownID = Bundle.main.bundleIdentifier
        return content.windows.contains {
            $0.owningApplication?.bundleIdentifier != ownID && !($0.title ?? "").isEmpty
        }
    }

    func requestScreenRecording() {
        CGRequestScreenCaptureAccess()
        if !CGPreflightScreenCaptureAccess() { openPrivacySettings("Privacy_ScreenCapture") }
    }

    func requestAccessibility() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true]
        _ = AXIsProcessTrustedWithOptions(options as CFDictionary)
        if !AXIsProcessTrusted() { openPrivacySettings("Privacy_Accessibility") }
    }

    func requestMedia(_ type: AVMediaType) async {
        let allowed = await AVCaptureDevice.requestAccess(for: type)
        if !allowed { openPrivacySettings(type == .audio ? "Privacy_Microphone" : "Privacy_Camera") }
    }

    func openPrivacySettings(_ pane: String = "Privacy") {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }

    @MainActor
    func restartApp() {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration) { _, error in
            if error == nil { DispatchQueue.main.async { NSApp.terminate(nil) } }
        }
    }
}
