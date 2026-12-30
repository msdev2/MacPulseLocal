import AppKit
import ApplicationServices
import Carbon

struct MousePlan: Decodable {
    let action: String
    let target: String
    let destination: String?
    let text: String?
    let amount: Int?
}

// Event construction adapted from Freefall's EventPoster.swift; see ThirdParty/Freefall/LICENSE.
@MainActor
enum MouseControl {
    private static let source: CGEventSource? = {
        let src = CGEventSource(stateID: .privateState)
        src?.userData = AgentSession.eventTag
        src?.localEventsSuppressionInterval = 0
        return src
    }()

    /// kCGMouseEventWindowUnderMousePointer(ThatCanHandleThisEvent).
    /// Adapted from Freefall EventPoster.swift so postToPid clicks route inside AppKit.
    private static let windowUnderPointer = CGEventField(rawValue: 91)!
    private static let windowThatCanHandle = CGEventField(rawValue: 92)!

    private static func windowID(pid: pid_t, at point: CGPoint) -> CGWindowID? {
        guard let info = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        var fallback: CGWindowID?
        for w in info {
            guard (w[kCGWindowOwnerPID as String] as? pid_t) == pid,
                  (w[kCGWindowLayer as String] as? Int) == 0,
                  let id = w[kCGWindowNumber as String] as? CGWindowID,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
            let r = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
            if r.contains(point) { return id }
            if fallback == nil { fallback = id }
        }
        return fallback
    }

    private static func find(_ label: String, in root: AXUIElement) -> (AXUIElement, CGPoint)? {
        guard !label.isEmpty else { return nil }
        var matches: [AXUIElement] = []
        var queue: [(AXUIElement, Int)] = [(root, 0)]
        if label == "frontmost window" {
            var focused: CFTypeRef?
            guard AXUIElementCopyAttributeValue(root, kAXFocusedWindowAttribute as CFString, &focused) == .success,
                  let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return nil }
            matches = [unsafeBitCast(focused, to: AXUIElement.self)]
            queue = []
        }
        var visited = 0
        while !queue.isEmpty && visited < 700 {
            let (element, depth) = queue.removeFirst()
            visited += 1
            func attr(_ name: String) -> CFTypeRef? {
                var value: CFTypeRef?
                return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
            }
            let labels = [attr(kAXTitleAttribute) as? String, attr(kAXDescriptionAttribute) as? String].compactMap { $0 }
            if labels.contains(where: { $0.caseInsensitiveCompare(label) == .orderedSame }) { matches.append(element) }
            if depth < 10, let children = attr(kAXChildrenAttribute) as? [AXUIElement] {
                queue.append(contentsOf: children.map { ($0, depth + 1) })
            }
        }
        guard matches.count == 1 else { return nil }
        let element = matches[0]
        var pos: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &pos) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success,
              let pos, let size, CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        guard AXValueGetValue(unsafeBitCast(pos, to: AXValue.self), .cgPoint, &p),
              AXValueGetValue(unsafeBitCast(size, to: AXValue.self), .cgSize, &s), s.width > 0, s.height > 0 else { return nil }
        return (element, CGPoint(x: p.x + s.width / 2, y: p.y + s.height / 2))
    }

    private static func post(_ event: CGEvent?, pid: pid_t? = nil, at point: CGPoint? = nil) {
        guard let event else { return }
        event.setIntegerValueField(.eventSourceUserData, value: AgentSession.eventTag)
        if let pid {
            if let point, let wid = windowID(pid: pid, at: point) {
                event.setIntegerValueField(windowUnderPointer, value: Int64(wid))
                event.setIntegerValueField(windowThatCanHandle, value: Int64(wid))
            }
            event.postToPid(pid)
        } else {
            event.post(tap: .cghidEventTap)
        }
    }

    static func moveDriveCursor(to point: CGPoint) {
        guard AgentMode.selected == .drive, AXIsProcessTrusted() else { return }
        CGWarpMouseCursorPosition(point)
        post(CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left))
    }

    static func sendShortcut(_ chord: String) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        return press(chord, pid: nil)
    }

    static func scrollFrontmost(lines: Int32) -> Bool {
        guard AXIsProcessTrusted() else { return false }
        let point = CGEvent(source: nil)?.location ?? .zero
        let event = CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0)
        event?.location = point
        post(event, pid: nil)
        return true
    }

    private static func mouse(_ type: CGEventType, _ point: CGPoint, _ button: CGMouseButton, count: Int64 = 1, pid: pid_t? = nil) {
        let event = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: point, mouseButton: button)
        event?.setIntegerValueField(.mouseEventClickState, value: count)
        post(event, pid: pid, at: point)
    }

    private static func press(_ chord: String, pid: pid_t? = nil) -> Bool {
        let parts = chord.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let key = parts.last else { return false }
        let keys: [String: Int] = [
            "a": kVK_ANSI_A, "b": kVK_ANSI_B, "c": kVK_ANSI_C, "d": kVK_ANSI_D, "e": kVK_ANSI_E,
            "f": kVK_ANSI_F, "g": kVK_ANSI_G, "h": kVK_ANSI_H, "i": kVK_ANSI_I, "j": kVK_ANSI_J,
            "k": kVK_ANSI_K, "l": kVK_ANSI_L, "m": kVK_ANSI_M, "n": kVK_ANSI_N, "o": kVK_ANSI_O,
            "p": kVK_ANSI_P, "q": kVK_ANSI_Q, "r": kVK_ANSI_R, "s": kVK_ANSI_S, "t": kVK_ANSI_T,
            "u": kVK_ANSI_U, "v": kVK_ANSI_V, "w": kVK_ANSI_W, "x": kVK_ANSI_X, "y": kVK_ANSI_Y,
            "z": kVK_ANSI_Z, "return": kVK_Return, "tab": kVK_Tab, "space": kVK_Space,
            "escape": kVK_Escape, "up": kVK_UpArrow, "down": kVK_DownArrow, "left": kVK_LeftArrow, "right": kVK_RightArrow,
            "0": kVK_ANSI_0, "1": kVK_ANSI_1, "2": kVK_ANSI_2, "3": kVK_ANSI_3, "4": kVK_ANSI_4,
            "5": kVK_ANSI_5, "6": kVK_ANSI_6, "7": kVK_ANSI_7, "8": kVK_ANSI_8, "9": kVK_ANSI_9,
            "[": kVK_ANSI_LeftBracket, "]": kVK_ANSI_RightBracket,
            "=": kVK_ANSI_Equal, "-": kVK_ANSI_Minus, "delete": kVK_Delete, "forwarddelete": kVK_ForwardDelete,
            "home": kVK_Home, "end": kVK_End, "pageup": kVK_PageUp, "pagedown": kVK_PageDown,
            "f1": kVK_F1, "f2": kVK_F2, "f3": kVK_F3, "f4": kVK_F4, "f5": kVK_F5, "f6": kVK_F6,
            "f7": kVK_F7, "f8": kVK_F8, "f9": kVK_F9, "f10": kVK_F10, "f11": kVK_F11, "f12": kVK_F12
        ]
        guard let code = keys[key] else { return false }
        var flags: CGEventFlags = []
        for modifier in parts.dropLast() {
            switch modifier {
            case "cmd", "command": flags.insert(.maskCommand)
            case "shift": flags.insert(.maskShift)
            case "option", "alt": flags.insert(.maskAlternate)
            case "ctrl", "control": flags.insert(.maskControl)
            default: return false
            }
        }
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(code), keyDown: down) else { return false }
            event.flags = flags
            post(event, pid: pid)
        }
        return true
    }

    static func agentStep(_ action: String, at point: CGPoint, end: CGPoint?, text: String?, expectedPID: pid_t, mode: AgentMode) -> Bool {
        guard mode == .background || mode == .drive, AXIsProcessTrusted(),
              let app = NSRunningApplication(processIdentifier: expectedPID), !app.isTerminated,
              (mode == .background || NSWorkspace.shared.frontmostApplication?.processIdentifier == expectedPID),
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier,
              !["com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty"].contains(app.bundleIdentifier ?? "") else { return false }
        let pid: pid_t? = mode == .background ? expectedPID : nil
        if mode == .drive && ["move", "click", "double_click", "right_click", "drag", "scroll_up", "scroll_down", "scroll_left", "scroll_right"].contains(action) {
            guard let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return false }
            var owner: pid_t?
            for window in windows {
                guard let bounds = window[kCGWindowBounds as String] as? [String: Any],
                      let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary), rect.contains(point),
                      ((window[kCGWindowAlpha as String] as? NSNumber)?.doubleValue ?? 1) > 0,
                      let pid = (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value else { continue }
                if pid == ProcessInfo.processInfo.processIdentifier,
                   let number = (window[kCGWindowNumber as String] as? NSNumber)?.intValue,
                   NSApp.windows.first(where: { $0.windowNumber == number })?.ignoresMouseEvents == true { continue }
                owner = pid
                break
            }
            guard owner == expectedPID else { return false }
        }
        switch action {
        case "move":
            if mode == .drive {
                post(CGEvent(mouseEventSource: source, mouseType: .mouseMoved, mouseCursorPosition: point, mouseButton: .left))
            }
        case "click":
            if mode == .background {
                var element: AXUIElement?
                let root = AXUIElementCreateApplication(expectedPID)
                if AXUIElementCopyElementAtPosition(root, Float(point.x), Float(point.y), &element) == .success,
                   let element {
                    var owner: pid_t = 0
                    guard AXUIElementGetPid(element, &owner) == .success, owner == expectedPID else { return false }
                    var role: CFTypeRef?
                    AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
                    if [kAXTextFieldRole, kAXTextAreaRole].contains(role as? String ?? ""),
                       AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success { return true }
                    if AXUIElementPerformAction(element, kAXPressAction as CFString) == .success { return true }
                }
            }
            mouse(.leftMouseDown, point, .left, pid: pid); mouse(.leftMouseUp, point, .left, pid: pid)
        case "double_click":
            for count: Int64 in 1...2 {
                mouse(.leftMouseDown, point, .left, count: count, pid: pid)
                mouse(.leftMouseUp, point, .left, count: count, pid: pid)
            }
        case "right_click":
            mouse(.rightMouseDown, point, .right, pid: pid); mouse(.rightMouseUp, point, .right, pid: pid)
        case "drag":
            guard let end else { return false }
            mouse(.leftMouseDown, point, .left, pid: pid)
            for i in 1...12 {
                let t = CGFloat(i) / 12
                mouse(.leftMouseDragged, CGPoint(x: point.x + (end.x - point.x) * t, y: point.y + (end.y - point.y) * t), .left, pid: pid)
            }
            mouse(.leftMouseUp, end, .left, pid: pid)
        case "scroll_up", "scroll_down", "scroll_left", "scroll_right":
            let horizontal = action == "scroll_left" || action == "scroll_right"
            let event = CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: horizontal ? 2 : 1,
                                wheel1: action == "scroll_up" ? 5 : action == "scroll_down" ? -5 : 0,
                                wheel2: action == "scroll_left" ? 5 : action == "scroll_right" ? -5 : 0, wheel3: 0)
            event?.location = point
            post(event, pid: pid)
        case "key":
            guard let text, text.count <= 40 else { return false }
            let parts = text.lowercased().split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
            guard !parts.isEmpty, parts.count <= 5,
                  parts.dropLast().allSatisfy({ ["command", "cmd", "control", "ctrl", "option", "alt", "shift"].contains($0) }),
                  Set(parts.dropLast()).count == parts.dropLast().count else { return false }
            return press(text, pid: pid)
        case "type":
            var focused: CFTypeRef?
            let system = mode == .background ? AXUIElementCreateApplication(expectedPID) : AXUIElementCreateSystemWide()
            guard let text, !text.isEmpty, text.count <= 4000,
                  AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
                  let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() else { return false }
            let element = unsafeBitCast(focused, to: AXUIElement.self)
            var ownerPID: pid_t = 0
            guard AXUIElementGetPid(element, &ownerPID) == .success, ownerPID == expectedPID else { return false }
            var role: CFTypeRef?, subrole: CFTypeRef?
            AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
            AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
            guard (role as? String) == kAXTextFieldRole || (role as? String) == kAXTextAreaRole,
                  (role as? String) != "AXSecureTextField",
                  (subrole as? String) != "AXSecureTextField" else { return false }
            if mode == .background,
               AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, text as CFString) == .success { return true }
            let units = Array(text.utf16)
            for down in [true, false] {
                guard let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down) else { return false }
                units.withUnsafeBufferPointer { event.keyboardSetUnicodeString(stringLength: units.count, unicodeString: $0.baseAddress) }
                post(event, pid: pid)
            }
        default: return false
        }
        return true
    }

    static func perform(_ plan: MousePlan) async -> String {
        guard AXIsProcessTrusted() else { return "कर्सर चलाने के लिए Accessibility अनुमति दें।" }
        let actions = ["move", "click", "double_click", "right_click", "scroll", "drag", "type", "key"]
        guard actions.contains(plan.action), let app = NSWorkspace.shared.frontmostApplication,
              app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return "पहले उस ऐप को सामने लाएँ जिसमें कार्रवाई करनी है।" }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        guard let (_, point) = find(plan.target, in: root) else { return "वह नियंत्रण स्पष्ट नहीं मिला। कृपया उसका नाम बताइए।" }
        if plan.action == "drag", find(plan.destination ?? "", in: root) == nil { return "खींचने की जगह स्पष्ट नहीं मिली।" }
        let cursor = CursorCompanion.shared
        cursor.show(at: point, caption: "लक्ष्य: \(plan.target)")
        defer { cursor.finish() }
        let alert = NSAlert()
        alert.messageText = "\(plan.action): \(plan.target)"
        alert.informativeText = "App: \(app.localizedName ?? "Unknown")\n\(plan.destination ?? plan.text ?? "")\nAction allow karein?"
        alert.addButton(withTitle: "Allow Once")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return "कार्रवाई रद्द कर दी गई है।" }
        app.activate()
        await cursor.travel(to: point, caption: "\(plan.action) · \(plan.target)")
        guard !Task.isCancelled else { return "कार्रवाई रद्द कर दी गई है।" }
        guard let (element, current) = find(plan.target, in: root), hypot(current.x - point.x, current.y - point.y) < 8 else {
            return "नियंत्रण बदल गया है। कार्रवाई रद्द कर दी गई है।"
        }
        var role: CFTypeRef?, subrole: CFTypeRef?
        AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
        AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
        if (role as? String) == "AXSecureTextField" || (subrole as? String) == "AXSecureTextField" {
            return "सुरक्षित फ़ील्ड में कार्रवाई की अनुमति नहीं है।"
        }
        switch plan.action {
        case "key":
            guard let chord = plan.text, press(chord) else { return "यह कीबोर्ड शॉर्टकट समर्थित नहीं है।" }
        case "move": CGWarpMouseCursorPosition(current)
        case "click":
            if AXUIElementPerformAction(element, kAXPressAction as CFString) != .success {
                mouse(.leftMouseDown, current, .left); mouse(.leftMouseUp, current, .left)
            }
        case "double_click":
            for count: Int64 in 1...2 {
                mouse(.leftMouseDown, current, .left, count: count)
                mouse(.leftMouseUp, current, .left, count: count)
            }
        case "right_click":
            mouse(.rightMouseDown, current, .right); mouse(.rightMouseUp, current, .right)
        case "scroll":
            let delta = Int32(max(-20, min(20, plan.amount ?? -3)))
            let event = CGEvent(scrollWheelEvent2Source: source, units: .line, wheelCount: 1, wheel1: delta, wheel2: 0, wheel3: 0)
            event?.location = current
            event?.post(tap: .cghidEventTap)
        case "drag":
            guard let (_, end) = find(plan.destination ?? "", in: root) else { return "खींचने की जगह बदल गई है।" }
            mouse(.leftMouseDown, current, .left)
            mouse(.leftMouseDragged, end, .left)
            mouse(.leftMouseUp, end, .left)
        case "type":
            guard let text = plan.text, !text.isEmpty, (role as? String) == kAXTextFieldRole || (role as? String) == kAXTextAreaRole else {
                return "संपादन योग्य टेक्स्ट फ़ील्ड चुनें।"
            }
            guard AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success else {
                return "टेक्स्ट फ़ील्ड सक्रिय नहीं हो सकी।"
            }
            let units = Array(text.utf16)
            for down in [true, false] {
                let event = CGEvent(keyboardEventSource: source, virtualKey: 0, keyDown: down)
                units.withUnsafeBufferPointer { event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: $0.baseAddress) }
                event?.post(tap: .cghidEventTap)
            }
        default: return "यह कार्रवाई समर्थित नहीं है।"
        }
        return "कार्रवाई पूरी हो गई है।"
    }
}
