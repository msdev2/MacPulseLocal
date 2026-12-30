import Foundation
import Combine

struct SpeechBackendConfig {
    let modelID: String
    let python: URL
    let modelPath: String
    let backend: String // "mlx" or "faster-whisper"
}

@MainActor
final class SpeechModelManager: ObservableObject {
    nonisolated static let mlxModelID = "mlx-whisper-large-v3-turbo"
    nonisolated static let mlxRepoID = "mlx-community/whisper-large-v3-turbo"

    @Published private(set) var models: [String] = []
    @Published private(set) var downloading = false
    @Published private(set) var message = ""

    nonisolated static var appSupportRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appending(path: "MacPulse Local")
    }

    nonisolated static var mlxPython: URL {
        appSupportRoot.appending(path: "speech_venv/bin/python")
    }

    nonisolated static var mlxModelsRoot: URL {
        appSupportRoot.appending(path: "speech_models")
    }

    nonisolated static var mlxTurboDir: URL {
        mlxModelsRoot.appending(path: mlxModelID)
    }

    nonisolated private static var fasterWhisperRoot: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Downloads/work/ai-video-bot/.toolchain_models")
    }

    nonisolated private static var fasterWhisperPython: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appending(path: "Downloads/work/ai-video-bot/.toolchain_venv/bin/python")
    }

    nonisolated static func hasMLXTurbo() -> Bool {
        let fm = FileManager.default
        guard fm.fileExists(atPath: mlxPython.path) else { return false }
        let weights = mlxTurboDir.appending(path: "weights.safetensors")
        let model = mlxTurboDir.appending(path: "model.safetensors")
        return fm.fileExists(atPath: weights.path) || fm.fileExists(atPath: model.path)
    }

    nonisolated static func activeBackend() -> SpeechBackendConfig {
        let fm = FileManager.default
        let selected = UserDefaults.standard.string(forKey: "speechModel") ?? ""

        if selected == mlxModelID || (selected.isEmpty && hasMLXTurbo()) {
            if hasMLXTurbo() {
                return SpeechBackendConfig(
                    modelID: mlxModelID,
                    python: mlxPython,
                    modelPath: mlxTurboDir.path,
                    backend: "mlx"
                )
            }
        }

        if selected.hasPrefix("faster-whisper-") && !selected.contains("/") {
            let chosen = fasterWhisperRoot.appending(path: selected)
            if fm.fileExists(atPath: chosen.appending(path: "model.bin").path) {
                return SpeechBackendConfig(
                    modelID: selected,
                    python: fasterWhisperPython,
                    modelPath: chosen.path,
                    backend: "faster-whisper"
                )
            }
        }

        // Fall back to MLX Turbo if installed, else any available faster-whisper model.
        if hasMLXTurbo() {
            return SpeechBackendConfig(
                modelID: mlxModelID,
                python: mlxPython,
                modelPath: mlxTurboDir.path,
                backend: "mlx"
            )
        }
        for candidate in ["faster-whisper-medium", "faster-whisper-small", "faster-whisper-base"] {
            let path = fasterWhisperRoot.appending(path: candidate)
            if fm.fileExists(atPath: path.appending(path: "model.bin").path) {
                return SpeechBackendConfig(
                    modelID: candidate,
                    python: fasterWhisperPython,
                    modelPath: path.path,
                    backend: "faster-whisper"
                )
            }
        }
        return SpeechBackendConfig(
            modelID: "faster-whisper-medium",
            python: fasterWhisperPython,
            modelPath: fasterWhisperRoot.appending(path: "faster-whisper-medium").path,
            backend: "faster-whisper"
        )
    }

    nonisolated static func modelPath() -> String {
        activeBackend().modelPath
    }

    nonisolated static func displayName(for modelID: String) -> String {
        switch modelID {
        case mlxModelID: return "Whisper Large V3 Turbo (MLX GPU · Fast & Best)"
        case "faster-whisper-medium": return "Whisper Medium (CPU · faster-whisper)"
        case "faster-whisper-small": return "Whisper Small (CPU · faster-whisper)"
        case "faster-whisper-base": return "Whisper Base (CPU · faster-whisper)"
        default: return modelID
        }
    }

    static func migrateRecognitionSettings() {
        let defaults = UserDefaults.standard
        if !defaults.bool(forKey: "speakerModeMigration") {
            let profile = appSupportRoot.appending(path: "voice-profile.json")
            if defaults.object(forKey: "voiceMatchMode") == nil && FileManager.default.fileExists(atPath: profile.path) {
                defaults.set(VoiceMatchMode.enrolled.rawValue, forKey: "voiceMatchMode")
            }
            defaults.set(true, forKey: "speakerModeMigration")
        }
        // Fix existing installs where voiceMatchMode was already saved as "all" despite an enrolled profile.
        if !defaults.bool(forKey: "enrolledVoiceFixMigration") {
            let profile = appSupportRoot.appending(path: "voice-profile.json")
            if FileManager.default.fileExists(atPath: profile.path) {
                defaults.set(VoiceMatchMode.enrolled.rawValue, forKey: "voiceMatchMode")
            }
            defaults.set(true, forKey: "enrolledVoiceFixMigration")
        }
        // Upgrade tiny 1.5B router default to the selected stronger model so multi-step commands don't loop.
        if !defaults.bool(forKey: "strongRouterModelMigration") {
            let current = defaults.string(forKey: "intentModel")
            let selected = defaults.string(forKey: "ollamaModel")
            if current == nil || current == "qwen2.5:1.5b" {
                defaults.set(selected ?? "qwen2.5vl:7b", forKey: "intentModel")
            }
            defaults.set(true, forKey: "strongRouterModelMigration")
        }
        if !defaults.bool(forKey: "mlxTurboUpgradeApplied") && hasMLXTurbo() {
            defaults.set(mlxModelID, forKey: "speechModel")
            defaults.set(true, forKey: "mlxTurboUpgradeApplied")
        }
        if !defaults.bool(forKey: "mediumRecognitionUpgrade") {
            let medium = fasterWhisperRoot.appending(path: "faster-whisper-medium/model.bin")
            if FileManager.default.fileExists(atPath: medium.path),
               [nil, "faster-whisper-small", "faster-whisper-base"].contains(defaults.string(forKey: "speechModel")) {
                defaults.set("faster-whisper-medium", forKey: "speechModel")
                defaults.set(true, forKey: "mediumRecognitionUpgrade")
            }
        }
        guard !defaults.bool(forKey: "speechQualityUpgradeApplied") else { return }
        let small = fasterWhisperRoot.appending(path: "faster-whisper-small/model.bin")
        if FileManager.default.fileExists(atPath: small.path),
           [nil, "faster-whisper-base"].contains(defaults.string(forKey: "speechModel")) {
            defaults.set("faster-whisper-small", forKey: "speechModel")
        }
        if defaults.string(forKey: "speechLanguage") == nil || defaults.string(forKey: "speechLanguage") == "hi" {
            defaults.set("hinglish", forKey: "speechLanguage")
        }
        defaults.set(true, forKey: "speechQualityUpgradeApplied")
    }

    init() { refresh() }

    func refresh() {
        var found: [String] = []
        if Self.hasMLXTurbo() { found.append(Self.mlxModelID) }
        let entries = (try? FileManager.default.contentsOfDirectory(at: Self.fasterWhisperRoot, includingPropertiesForKeys: nil)) ?? []
        let faster = entries.filter {
            $0.lastPathComponent.hasPrefix("faster-whisper-")
                && FileManager.default.fileExists(atPath: $0.appending(path: "model.bin").path)
        }.map(\.lastPathComponent).sorted()
        found.append(contentsOf: faster)
        models = found
    }

    func downloadMLXTurbo() {
        guard !downloading else { return }
        guard let script = Bundle.main.url(forResource: "download_whisper", withExtension: "py") else {
            message = "Download bridge उपलब्ध नहीं है।"; return
        }
        guard FileManager.default.fileExists(atPath: Self.mlxPython.path) else {
            message = "MLX speech environment नहीं मिला (speech_venv)।"
            return
        }
        downloading = true
        message = "Whisper Large V3 Turbo (MLX) डाउनलोड हो रहा है…"
        let destination = Self.mlxTurboDir.path
        let python = Self.mlxPython
        Task { @MainActor in
            let success = await Task.detached(priority: .utility) {
                let process = Process()
                process.executableURL = python
                process.arguments = [script.path, destination, Self.mlxRepoID]
                process.environment = ProcessInfo.processInfo.environment.merging(["HF_HUB_DISABLE_TELEMETRY": "1"]) { _, new in new }
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                do { try process.run(); process.waitUntilExit(); return process.terminationStatus == 0 }
                catch { return false }
            }.value
            downloading = false
            refresh()
            if success && models.contains(Self.mlxModelID) {
                UserDefaults.standard.set(Self.mlxModelID, forKey: "speechModel")
                message = "Whisper Large V3 Turbo (MLX) चुना गया है।"
            } else {
                message = "डाउनलोड पूरा नहीं हुआ। नेटवर्क जाँचें।"
            }
        }
    }

    func downloadMedium() {
        guard !downloading else { return }
        guard let script = Bundle.main.url(forResource: "download_whisper", withExtension: "py") else {
            message = "Download bridge उपलब्ध नहीं है।"; return
        }
        downloading = true
        message = "Whisper medium डाउनलोड हो रहा है…"
        let destination = Self.fasterWhisperRoot.appending(path: "faster-whisper-medium").path
        let python = Self.fasterWhisperPython
        Task { @MainActor in
            let success = await Task.detached(priority: .utility) {
                let process = Process()
                process.executableURL = python
                process.arguments = [script.path, destination, "faster-whisper-medium"]
                process.environment = ProcessInfo.processInfo.environment.merging(["HF_HUB_DISABLE_TELEMETRY": "1"]) { _, new in new }
                process.standardOutput = FileHandle.nullDevice
                process.standardError = FileHandle.nullDevice
                do { try process.run(); process.waitUntilExit(); return process.terminationStatus == 0 }
                catch { return false }
            }.value
            downloading = false
            refresh()
            if success && models.contains("faster-whisper-medium") {
                UserDefaults.standard.set("faster-whisper-medium", forKey: "speechModel")
                message = "Whisper medium चुना गया है।"
            } else { message = "डाउनलोड पूरा नहीं हुआ। नेटवर्क और ai-video-bot environment जाँचें।" }
        }
    }
}
