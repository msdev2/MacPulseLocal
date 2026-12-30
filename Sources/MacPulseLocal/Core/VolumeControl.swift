import Foundation

enum VolumeControl {
    enum Direction { case down(Int), up, mute, unmute, set(Int) }

    static func apply(_ direction: Direction, onSuccess: (() -> Void)? = nil) async -> String {
        let script: String
        let message: String
        switch direction {
        case .set(let level):
            script = "set volume output muted false\nset volume output volume \(min(100, max(0, level)))"
            message = "Volume \(level)% कर दिया है।"
        case .down(let step):
            script = "set v to output volume of (get volume settings)\nif v < \(step) then\nset volume output volume 0\nelse\nset volume output volume (v - \(step))\nend if"
            message = "Volume कम कर दिया है।"
        case .up:
            script = "set v to output volume of (get volume settings)\nif v > 90 then\nset volume output volume 100\nelse\nset volume output volume (v + 10)\nend if"
            message = "Volume बढ़ा दिया है।"
        case .mute:
            script = "set volume output muted true"
            message = "Volume mute कर दिया है।"
        case .unmute:
            script = "set volume output muted false"
            message = "Volume unmute कर दिया है।"
        }
        let success = await Task.detached(priority: .userInitiated) {
            let process = Process()
            let output = Pipe()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", "set beforeVolume to output volume of (get volume settings)\n" + script + "\nset s to get volume settings\nreturn (beforeVolume as text) & \":\" & (output volume of s as text) & \":\" & (output muted of s as text)"]
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                let data = output.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                guard process.terminationStatus == 0, let result = String(data: data, encoding: .utf8) else { return false }
                let parts = result.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: ":")
                guard parts.count == 3, let before = Int(parts[0]), let after = Int(parts[1]) else { return false }
                switch direction {
                case .set(let level): return after == level && parts[2] == "false"
                case .down: return after < before
                case .up: return after > before
                case .mute: return parts[2] == "true"
                case .unmute: return parts[2] == "false"
                }
            } catch { return false }
        }.value
        if success { onSuccess?() }
        return success ? message : "Mac ka output volume change nahi ho saka."
    }
}
