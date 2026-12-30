import Foundation

enum InstantCommand: Equatable {
    case system(action: String, level: Double? = nil)
    case volume(direction: String, level: Int? = nil)
    case screenshot
}

/// Freefall-style deterministic command parser executed before any LLM call.
/// Covers MacPulse's built-in system controls across English, Hinglish, and Hindi
/// so simple device commands never depend on a small router model guessing correctly.
enum InstantCommands {
    private static let questionOrCompound: Set<String> = [
        "what", "why", "how", "where", "when", "which", "who",
        "is", "are", "was", "were", "can", "could", "should", "would",
        "check", "status", "explain", "about", "tell",
        "and", "then", "or", "if", "after", "before", "with", "for", "from", "in",
        "क्या", "क्यों", "कैसे", "कहाँ", "कहां", "कब", "कौन",
        "है", "हैं", "था", "थे", "बताओ", "चेक", "स्टेटस",
        "और", "फिर", "या", "अगर", "में"
    ]

    private static let onTokens: Set<String> = [
        "on", "enable", "enabled", "start", "chalu", "chaloo",
        "ऑन", "चालू", "शुरू", "एनेबल", "इनेबल"
    ]
    private static let offTokens: Set<String> = [
        "off", "disable", "disabled", "stop", "band", "bund",
        "ऑफ", "ऑफ़", "बंद", "बन्द", "डिसेबल"
    ]
    private static let upTokens: Set<String> = [
        "up", "increase", "raise", "higher", "louder", "badhao", "badha", "jyada", "zyada", "tez",
        "बढ़ाओ", "बढ़ा", "ज़्यादा", "ज्यादा", "तेज़", "तेज", "ऊपर"
    ]
    private static let downTokens: Set<String> = [
        "down", "decrease", "lower", "reduce", "quieter", "kam", "dhima", "dheema",
        "घटाओ", "घटा", "कम", "धीमा", "धीमे", "नीचे"
    ]
    private static let muteTokens: Set<String> = ["mute", "silent", "म्यूट", "चुप"]
    private static let unmuteTokens: Set<String> = ["unmute", "अनम्यूट"]

    private static let bluetoothTokens: Set<String> = ["bluetooth", "bt", "ब्लूटूथ", "ब्लुटूथ"]
    private static let wifiTokens: Set<String> = ["wifi", "वाईफाई", "वाइफाइ", "वाईफ़ाई"]
    private static let darkTokens: Set<String> = ["dark", "डार्क"]
    private static let lightTokens: Set<String> = ["light", "लाइट"]
    private static let brightnessTokens: Set<String> = ["brightness", "ब्राइटनेस", "रोशनी"]
    private static let volumeTokens: Set<String> = ["volume", "vol", "वॉल्यूम", "आवाज़", "आवाज", "साउंड"]
    private static let lockTokens: Set<String> = ["lock", "लॉक"]
    private static let sleepTokens: Set<String> = ["sleep", "स्लीप"]
    private static let shutdownTokens: Set<String> = ["shutdown", "शटडाउन"]
    private static let logoutTokens: Set<String> = ["logout", "signout", "लॉगआउट"]
    private static let screenshotTokens: Set<String> = ["screenshot", "स्क्रीनशॉट"]

    private static let fillers: Set<String> = [
        "please", "plz", "the", "my", "this", "a", "an", "to", "by", "at",
        "turn", "switch", "set", "put", "make", "keep", "go", "take", "capture", "copy",
        "mac", "macbook", "computer", "laptop", "system", "display", "screen",
        "mode", "sound", "audio", "percent", "percentage", "level",
        "karo", "kar", "do", "de", "dijiye", "karein", "kijiye", "kardo", "banao",
        "करो", "कर", "दो", "दीजिए", "करें", "कीजिए", "करदो", "बनाओ", "कृपया",
        "को", "का", "की", "के", "पर", "से", "मोड", "मैक", "मैकबुक", "कंप्यूटर",
        "लैपटॉप", "सिस्टम", "स्क्रीन", "डिस्प्ले", "प्रतिशत", "परसेंट", "ले", "लो", "कॉपी"
    ]

    static func parse(_ input: String) -> InstantCommand? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 80, !trimmed.contains("?") else { return nil }

        var normalized = trimmed.lowercased()
        let joins: [(String, String)] = [
            ("wi-fi", "wifi"), ("wi fi", "wifi"),
            ("वाई-फाई", "वाईफाई"), ("वाई फाई", "वाईफाई"),
            ("ब्लू-टूथ", "ब्लूटूथ"), ("ब्लू टूथ", "ब्लूटूथ"),
            ("shut down", "shutdown"), ("shut-down", "shutdown"),
            ("शट डाउन", "शटडाउन"), ("शट-डाउन", "शटडाउन"),
            ("log out", "logout"), ("log-out", "logout"),
            ("sign out", "signout"), ("sign-out", "signout"),
            ("लॉग आउट", "लॉगआउट"), ("लॉग-आउट", "लॉगआउट"),
            ("turn on", "on"), ("turn off", "off"),
            ("switch on", "on"), ("switch off", "off"),
            ("screen shot", "screenshot"), ("स्क्रीन शॉट", "स्क्रीनशॉट"),
            ("kar do", "kardo"), ("कर दो", "करदो"),
            ("अन म्यूट", "अनम्यूट")
        ]
        for (source, replacement) in joins {
            normalized = normalized.replacingOccurrences(of: source, with: replacement)
        }

        let rawTokens = normalized
            .replacingOccurrences(of: "%", with: " ")
            .components(separatedBy: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
            .filter { !$0.isEmpty }
        guard !rawTokens.isEmpty, rawTokens.count <= 8 else { return nil }

        let tokenSet = Set(rawTokens)
        guard tokenSet.isDisjoint(with: questionOrCompound) else { return nil }

        let hasOn = !tokenSet.isDisjoint(with: onTokens)
        let hasOff = !tokenSet.isDisjoint(with: offTokens)
        let hasUp = !tokenSet.isDisjoint(with: upTokens)
        let hasDown = !tokenSet.isDisjoint(with: downTokens)
        let hasMute = !tokenSet.isDisjoint(with: muteTokens)
        let hasUnmute = !tokenSet.isDisjoint(with: unmuteTokens)

        let numberToken = rawTokens.first { $0.allSatisfy(\.isNumber) }
        let numberValue: Int? = numberToken.flatMap { token in
            let ascii = token.compactMap(\.wholeNumberValue).map(String.init).joined()
            guard let value = Int(ascii), (0...100).contains(value) else { return nil }
            return value
        }

        let knownActionWords = onTokens
            .union(offTokens)
            .union(upTokens)
            .union(downTokens)
            .union(muteTokens)
            .union(unmuteTokens)
            .union(bluetoothTokens)
            .union(wifiTokens)
            .union(darkTokens)
            .union(lightTokens)
            .union(brightnessTokens)
            .union(volumeTokens)
            .union(lockTokens)
            .union(sleepTokens)
            .union(shutdownTokens)
            .union(logoutTokens)
            .union(screenshotTokens)
            .union(fillers)
            .union(["theme", "थीम", "appearance", "all", "sab", "sabhi", "सभी", "सब", "app", "apps", "ऐप", "एप्स", "close", "quit"])

        let hasUnknown = rawTokens.contains { token in
            !knownActionWords.contains(token) && !token.allSatisfy(\.isNumber)
        }
        guard !hasUnknown else { return nil }

        // Bluetooth on/off
        if !tokenSet.isDisjoint(with: bluetoothTokens), hasOn != hasOff {
            return .system(action: hasOn ? "bluetooth_on" : "bluetooth_off")
        }

        // Wi-Fi on/off
        if !tokenSet.isDisjoint(with: wifiTokens), hasOn != hasOff {
            return .system(action: hasOn ? "wifi_on" : "wifi_off")
        }

        // Appearance dark/light (require mode/appearance context to avoid unrelated phrases)
        let hasDark = !tokenSet.isDisjoint(with: darkTokens)
        let hasLight = !tokenSet.isDisjoint(with: lightTokens)
        let hasAppearanceContext = !tokenSet.isDisjoint(with: Set(["mode", "मोड", "theme", "थीम", "appearance"]))
        if hasDark != hasLight && hasAppearanceContext {
            if hasDark {
                return .system(action: hasOff && !hasOn ? "light" : "dark")
            }
            return .system(action: hasOff && !hasOn ? "dark" : "light")
        }

        // Display brightness
        if !tokenSet.isDisjoint(with: brightnessTokens) {
            if let numberValue, !hasUp, !hasDown {
                return .system(action: "brightness_set", level: Double(numberValue))
            }
            if hasUp != hasDown {
                return .system(action: hasUp ? "brightness_up" : "brightness_down")
            }
        }

        // System volume / mute
        let hasVolume = !tokenSet.isDisjoint(with: volumeTokens)
        if hasVolume {
            if hasUnmute && !hasMute { return .volume(direction: "unmute") }
            if hasMute && !hasUnmute { return .volume(direction: "mute") }
            if let numberValue, !hasUp, !hasDown { return .volume(direction: "set", level: numberValue) }
            if hasUp != hasDown { return .volume(direction: hasUp ? "up" : "down") }
        }
        if (hasMute != hasUnmute) && tokenSet.intersection(bluetoothTokens.union(wifiTokens)).isEmpty {
            return .volume(direction: hasUnmute ? "unmute" : "mute")
        }

        // Lock screen
        if !tokenSet.isDisjoint(with: lockTokens),
           !tokenSet.isDisjoint(with: Set(["screen", "mac", "macbook", "computer", "स्क्रीन", "मैक"])) {
            return .system(action: "lock")
        }

        // Explicit power actions (still guarded by confirmation dialog in SystemActions)
        if !tokenSet.isDisjoint(with: shutdownTokens), !hasOff {
            return .system(action: "shutdown")
        }
        if !tokenSet.isDisjoint(with: sleepTokens), !hasOff {
            return .system(action: "sleep")
        }
        if !tokenSet.isDisjoint(with: logoutTokens) {
            return .system(action: "logout")
        }

        // Close / quit all apps (still guarded by confirmation dialog in SystemActions)
        let hasCloseAllVerb = !tokenSet.isDisjoint(with: Set(["close", "quit", "band", "bund", "बंद", "बन्द"]))
        let hasAll = !tokenSet.isDisjoint(with: Set(["all", "sab", "sabhi", "सभी", "सब"]))
        let hasApps = !tokenSet.isDisjoint(with: Set(["app", "apps", "ऐप", "एप्स"]))
        if hasCloseAllVerb && hasAll && hasApps {
            return .system(action: "close_all")
        }

        // Screenshot to clipboard
        if !tokenSet.isDisjoint(with: screenshotTokens) {
            return .screenshot
        }

        return nil
    }
}
