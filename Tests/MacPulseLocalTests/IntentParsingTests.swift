import XCTest
@testable import MacPulseLocal

final class IntentParsingTests: XCTestCase {
    func testIntentKindsDecodeFromModelJSON() throws {
        let data = #"{"kind":"review_screen","instruction":"spacing check karo","needsConfirmation":true,"responseLanguage":"hinglish"}"#.data(using: .utf8)!
        let intent = try JSONDecoder().decode(NaturalIntent.self, from: data)
        XCTAssertEqual(intent.kind, .reviewScreen)
        XCTAssertTrue(intent.needsConfirmation)
    }

    func testInstalledAppsMatchStripsGenericSuffixesAndSpaces() {
        let candidates = ["Safari", "Google Chrome", "Notes", "Antigravity", "Antigravity IDE"]
        XCTAssertEqual(InstalledApps.match("safari", in: candidates), "Safari")
        XCTAssertEqual(InstalledApps.match("Safari browser", in: candidates), "Safari")
        XCTAssertEqual(InstalledApps.match("Safari app", in: candidates), "Safari")
        XCTAssertEqual(InstalledApps.match("Safari ब्राउज़र", in: candidates), "Safari")
        XCTAssertEqual(InstalledApps.match("google chrome browser", in: candidates), "Google Chrome")
        XCTAssertEqual(InstalledApps.match("Anti gravity", in: candidates), "Antigravity")
        XCTAssertEqual(InstalledApps.match("Anti-gravity", in: candidates), "Antigravity")
        XCTAssertEqual(InstalledApps.match("Antigravity IDE", in: candidates), "Antigravity IDE")
        XCTAssertNil(InstalledApps.match("Unknown browser", in: candidates))
    }

    func testExplicitOpenAppResolvesHinglishWithoutMisrouting() {
        let candidates = ["Safari", "Google Chrome", "Notes", "Antigravity", "Antigravity IDE", "Mail"]
        XCTAssertEqual(InstalledApps.explicitOpenApp(in: "Antigravity open करो", candidates: candidates), "Antigravity")
        XCTAssertEqual(InstalledApps.explicitOpenApp(in: "Anti gravity open karo", candidates: candidates), "Antigravity")
        XCTAssertEqual(InstalledApps.explicitOpenApp(in: "Anti-gravity open करो", candidates: candidates), "Antigravity")
        XCTAssertEqual(InstalledApps.explicitOpenApp(in: "एंटी ग्रेविटी ओपन करो", candidates: candidates), "Antigravity")
        XCTAssertEqual(InstalledApps.explicitOpenApp(in: "Antigravity IDE open करो", candidates: candidates), "Antigravity IDE")
        XCTAssertEqual(InstalledApps.explicitOpenApp(in: "Safari browser open करो", candidates: candidates), "Safari")
        XCTAssertEqual(InstalledApps.explicitOpenApp(in: "सफारी ब्राउज़र ओपन करो", candidates: candidates), "Safari")
        XCTAssertEqual(InstalledApps.explicitOpenApp(in: "Google Chrome browser open karo", candidates: candidates), "Google Chrome")
        XCTAssertEqual(InstalledApps.explicitOpenApp(in: "Mail open करो", candidates: candidates), "Mail")

        XCTAssertNil(InstalledApps.explicitOpenApp(in: "Mac shutdown करो", candidates: candidates))
        XCTAssertNil(InstalledApps.explicitOpenApp(in: "close all apps", candidates: candidates))
        XCTAssertNil(InstalledApps.explicitOpenApp(in: "Antigravity close karo", candidates: candidates))
        XCTAssertNil(InstalledApps.explicitOpenApp(in: "Safari open और Gmail check करो", candidates: candidates))
        XCTAssertNil(InstalledApps.explicitOpenApp(in: "Chrome में YouTube open करो", candidates: candidates))
        XCTAssertNil(InstalledApps.explicitOpenApp(in: "YouTube open करो", candidates: candidates))
    }

    func testDestructiveSystemActionsAreGuarded() {
        XCTAssertTrue(IntentRouter.destructiveSystemActions.contains("shutdown"))
        XCTAssertTrue(IntentRouter.destructiveSystemActions.contains("sleep"))
        XCTAssertTrue(IntentRouter.destructiveSystemActions.contains("logout"))
        XCTAssertTrue(IntentRouter.destructiveSystemActions.contains("close_all"))
        XCTAssertTrue(IntentRouter.destructiveSystemActions.contains("force_quit"))
        XCTAssertFalse(IntentRouter.destructiveSystemActions.contains("dark"))
    }

    func testInstantCommandsCoverEnglishHinglishAndHindi() {
        XCTAssertEqual(InstantCommands.parse("Bluetooth off करो"), .system(action: "bluetooth_off"))
        XCTAssertEqual(InstantCommands.parse("bluetooth band kar do"), .system(action: "bluetooth_off"))
        XCTAssertEqual(InstantCommands.parse("ब्लूटूथ बंद करो"), .system(action: "bluetooth_off"))
        XCTAssertEqual(InstantCommands.parse("turn on bluetooth"), .system(action: "bluetooth_on"))
        XCTAssertEqual(InstantCommands.parse("Bluetooth चालू करो"), .system(action: "bluetooth_on"))

        XCTAssertEqual(InstantCommands.parse("Wi-Fi off करो"), .system(action: "wifi_off"))
        XCTAssertEqual(InstantCommands.parse("wifi on"), .system(action: "wifi_on"))
        XCTAssertEqual(InstantCommands.parse("वाई-फाई चालू करो"), .system(action: "wifi_on"))

        XCTAssertEqual(InstantCommands.parse("dark mode on करो"), .system(action: "dark"))
        XCTAssertEqual(InstantCommands.parse("dark mode off करो"), .system(action: "light"))
        XCTAssertEqual(InstantCommands.parse("light mode चालू करो"), .system(action: "light"))

        XCTAssertEqual(InstantCommands.parse("brightness 60% करो"), .system(action: "brightness_set", level: 60))
        XCTAssertEqual(InstantCommands.parse("brightness कम करो"), .system(action: "brightness_down"))
        XCTAssertEqual(InstantCommands.parse("brightness बढ़ाओ"), .system(action: "brightness_up"))

        XCTAssertEqual(InstantCommands.parse("volume 40%"), .volume(direction: "set", level: 40))
        XCTAssertEqual(InstantCommands.parse("volume कम करो"), .volume(direction: "down"))
        XCTAssertEqual(InstantCommands.parse("volume बढ़ाओ"), .volume(direction: "up"))
        XCTAssertEqual(InstantCommands.parse("mute"), .volume(direction: "mute"))
        XCTAssertEqual(InstantCommands.parse("unmute करो"), .volume(direction: "unmute"))

        XCTAssertEqual(InstantCommands.parse("screen lock करो"), .system(action: "lock"))
        XCTAssertEqual(InstantCommands.parse("Mac shutdown करो"), .system(action: "shutdown"))
        XCTAssertEqual(InstantCommands.parse("close all apps"), .system(action: "close_all"))
        XCTAssertEqual(InstantCommands.parse("सभी ऐप बंद करो"), .system(action: "close_all"))
        XCTAssertEqual(InstantCommands.parse("screenshot लो"), .screenshot)

        // Questions, unrelated words, and compound requests must fall through to the router.
        XCTAssertNil(InstantCommands.parse("Bluetooth off है?"))
        XCTAssertNil(InstantCommands.parse("Bluetooth status check करो"))
        XCTAssertNil(InstantCommands.parse("Antigravity open करो"))
        XCTAssertNil(InstantCommands.parse("light on करो"))
        XCTAssertNil(InstantCommands.parse("Wi-Fi off और Bluetooth off करो"))
        XCTAssertNil(InstantCommands.parse("screenshot review करो"))
    }

    func testLiveControlCommandsCoverEnglishHinglishAndHindi() {
        XCTAssertEqual(InstantCommands.parseLiveControl("scroll down"), .scroll(lines: -8))
        XCTAssertEqual(InstantCommands.parseLiveControl("नीचे स्क्रॉल करो"), .scroll(lines: -8))
        XCTAssertEqual(InstantCommands.parseLiveControl("upar scroll karo"), .scroll(lines: 8))
        XCTAssertEqual(InstantCommands.parseLiveControl("new tab"), .shortcut(chord: "command+t", message: "New tab खोल दिया है।"))
        XCTAssertEqual(InstantCommands.parseLiveControl("नया टैब खोलो"), .shortcut(chord: "command+t", message: "New tab खोल दिया है।"))
        XCTAssertEqual(InstantCommands.parseLiveControl("refresh page"), .shortcut(chord: "command+r", message: "Page refresh कर दिया है।"))
        XCTAssertEqual(InstantCommands.parseLiveControl("स्पॉटलाइट खोलो"), .shortcut(chord: "command+space", message: "Spotlight खोल दिया है।"))
        XCTAssertEqual(InstantCommands.parseLiveControl("undo"), .shortcut(chord: "command+z", message: "Undo कर दिया है।"))
        XCTAssertEqual(InstantCommands.parseLiveControl("open mac clear"), .macpulse(action: "mac_clear"))
        XCTAssertEqual(InstantCommands.parseLiveControl("मैक क्लियर खोलो"), .macpulse(action: "mac_clear"))
        XCTAssertEqual(InstantCommands.parseLiveControl("open screen ai"), .macpulse(action: "screen_ai"))
        XCTAssertEqual(InstantCommands.parseLiveControl("edit screenshot"), .macpulse(action: "screenshot_edit"))
        XCTAssertEqual(InstantCommands.parseLiveControl("open rewrite"), .macpulse(action: "rewrite"))
        XCTAssertEqual(InstantCommands.parseLiveControl("open clipboard"), .macpulse(action: "clipboard"))
        XCTAssertNil(InstantCommands.parseLiveControl("how do I scroll down?"))
    }

    func testMultiTurnFollowUpDetectionAndCancel() {
        XCTAssertEqual(IntentRouter.detectIncompleteFollowUp("change desktop wallpaper")?.kind, .wallpaper)
        XCTAssertEqual(IntentRouter.detectIncompleteFollowUp("desktop का wallpaper change करो।")?.kind, .wallpaper)
        XCTAssertEqual(IntentRouter.detectIncompleteFollowUp("मेरे MacBook का wallpaper बदल दो")?.kind, .wallpaper)
        XCTAssertEqual(IntentRouter.detectIncompleteFollowUp("wallpaper बदलो")?.kind, .wallpaper)
        XCTAssertNil(IntentRouter.detectIncompleteFollowUp("set space wallpaper"))
        XCTAssertEqual(IntentRouter.detectIncompleteFollowUp("need to post something in facebook")?.kind, .socialPost(platform: "Facebook"))
        XCTAssertEqual(IntentRouter.detectIncompleteFollowUp("facebook par post karna hai")?.kind, .socialPost(platform: "Facebook"))
        XCTAssertNil(IntentRouter.detectIncompleteFollowUp("post trending topic from youtube on facebook"))
        XCTAssertEqual(IntentRouter.detectIncompleteFollowUp("open browser")?.kind, .openBrowser)
        XCTAssertEqual(IntentRouter.detectIncompleteFollowUp("ब्राउज़र खोलो")?.kind, .openBrowser)
        XCTAssertEqual(IntentRouter.detectIncompleteFollowUp("open website")?.kind, .openWebsite)
        XCTAssertEqual(IntentRouter.detectIncompleteFollowUp("open app")?.kind, .openApp)
        XCTAssertEqual(IntentRouter.detectIncompleteFollowUp("close app")?.kind, .closeApp)
        XCTAssertEqual(IntentRouter.detectIncompleteFollowUp("uninstall app")?.kind, .uninstallApp)
        XCTAssertEqual(IntentRouter.detectIncompleteFollowUp("search")?.kind, .search)
        XCTAssertTrue(IntentRouter.isCancelPhrase("cancel"))
        XCTAssertTrue(IntentRouter.isCancelPhrase("छोड़ो"))
        XCTAssertFalse(IntentRouter.isCancelPhrase("avengers"))
    }

    @MainActor
    func testExtractFirstCodeBlockForScreenQA() {
        let sample = "Error: missing return.\n```swift\nreturn 42\n```\nDone."
        XCTAssertEqual(MacPulseTools.extractFirstCodeBlock(from: sample), "return 42")
        XCTAssertNil(MacPulseTools.extractFirstCodeBlock(from: "No code block here"))
    }

    @MainActor
    func testMacPulseToolsResolveStandardFolders() {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        XCTAssertEqual(MacPulseTools.resolveFolder("Downloads")?.path, home + "/Downloads")
        XCTAssertEqual(MacPulseTools.resolveFolder("Desktop folder")?.path, home + "/Desktop")
        XCTAssertEqual(MacPulseTools.resolveFolder("डॉक्यूमेंट")?.path, home + "/Documents")
        XCTAssertNil(MacPulseTools.resolveFolder("somewhere vague"))
    }

    func testSpeakerVerifierDistinguishesVoicesAndRejectsSilence() {
        let sampleRate = 16000.0
        let duration = 2.0
        let count = Int(sampleRate * duration)

        func synthVoice(f0: Double, formantWeights: [Double], amplitude: Double) -> [Float] {
            (0..<count).map { i in
                let t = Double(i) / sampleRate
                var value = 0.0
                for (index, weight) in formantWeights.enumerated() {
                    value += weight * sin(2 * .pi * f0 * Double(index + 1) * t)
                }
                return Float(amplitude * value)
            }
        }

        let speakerA = synthVoice(f0: 120, formantWeights: [1.0, 0.8, 0.4, 0.2, 0.1], amplitude: 0.2)
        let speakerAQuieter = synthVoice(f0: 122, formantWeights: [1.0, 0.8, 0.4, 0.2, 0.1], amplitude: 0.08)
        let speakerB = synthVoice(f0: 255, formantWeights: [0.3, 0.5, 1.0, 0.7, 0.6], amplitude: 0.2)
        let silence = [Float](repeating: 0, count: count)

        let profileA = SpeakerVerifier.extractProfile(from: speakerA, name: "A")
        let profileAQuieter = SpeakerVerifier.extractProfile(from: speakerAQuieter, name: "A2")
        let profileB = SpeakerVerifier.extractProfile(from: speakerB, name: "B")

        XCTAssertNotNil(profileA)
        XCTAssertNotNil(profileAQuieter)
        XCTAssertNotNil(profileB)
        XCTAssertNil(SpeakerVerifier.extractProfile(from: silence, name: "Silent"))

        if let profileA, let profileAQuieter, let profileB {
            let sameScore = SpeakerVerifier.similarity(profileA, profileAQuieter)
            let diffScore = SpeakerVerifier.similarity(profileA, profileB)
            XCTAssertGreaterThan(sameScore, 0.90)
            XCTAssertLessThan(diffScore, sameScore)
            XCTAssertLessThan(diffScore, 0.80)
        }
    }

    func testStorageInventoryFastSizeRespectsExclusions() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("macpulse-size-" + UUID().uuidString)
        let includedDir = root.appendingPathComponent("keep")
        let excludedDir = root.appendingPathComponent("skip")
        defer { try? FileManager.default.removeItem(at: root) }

        try FileManager.default.createDirectory(at: includedDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: excludedDir, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 4096).write(to: includedDir.appendingPathComponent("a.bin"))
        try Data(repeating: 2, count: 16384).write(to: excludedDir.appendingPathComponent("b.bin"))

        let full = StorageInventory.fastSize(at: root)
        let filtered = StorageInventory.fastSize(at: root, excluded: [excludedDir.standardizedFileURL.path])

        XCTAssertFalse(full.truncated)
        XCTAssertFalse(filtered.truncated)
        XCTAssertGreaterThanOrEqual(full.bytes, 20480)
        XCTAssertGreaterThanOrEqual(filtered.bytes, 4096)
        XCTAssertLessThan(filtered.bytes, full.bytes)
    }

    func testReviewTokenRegexMatchesScriptToken() {
        let html = #"<script>const token = "abc-123_XYZ";</script>"#
        let range = html.range(of: #"const token = "[^"]+""#, options: .regularExpression)
        XCTAssertNotNil(range)
        let token = range.map { String(html[$0]).components(separatedBy: "\"")[1] }
        XCTAssertEqual(token, "abc-123_XYZ")
    }
}
