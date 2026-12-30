import AppKit
import ApplicationServices

/// A bounded, per-frame view of the target application's accessibility tree.
@MainActor
struct AccessibleControls {
    private var elements: [Int: AXUIElement] = [:]
    private var lines: [String] = []
    var description: String { lines.isEmpty ? "No controls available" : lines.joined(separator: "\n") }

    private static func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success else { return nil }
        return value
    }

    static func snapshot(pid: pid_t) -> Self {
        var result = Self()
        guard AXIsProcessTrusted() else { return result }
        var queue: [(AXUIElement, Int)] = [(AXUIElementCreateApplication(pid), 0)]
        let roles: Set<String> = ["AXButton", "AXCheckBox", "AXRadioButton", "AXPopUpButton",
                                 "AXComboBox", "AXTextField", "AXTextArea", "AXSwitch",
                                 "AXTab", "AXMenuItem", "AXRow", "AXSlider", "AXDisclosureTriangle"]
        var index = 0
        while index < queue.count && index < 700 && result.elements.count < 100 {
            let (element, depth) = queue[index]
            index += 1
            let role = attribute(element, kAXRoleAttribute) as? String ?? ""
            let subrole = attribute(element, kAXSubroleAttribute) as? String ?? ""
            if roles.contains(role), subrole != "AXSecureTextField",
               role != "AXSecureTextField",
               (attribute(element, kAXEnabledAttribute) as? Bool) != false {
                let title = attribute(element, kAXTitleAttribute) as? String
                let detail = attribute(element, kAXDescriptionAttribute) as? String
                let label = [title, detail].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " / ")
                let value: String
                if ["AXCheckBox", "AXSwitch", "AXRadioButton", "AXSlider"].contains(role) {
                    value = (attribute(element, kAXValueAttribute) as? NSNumber)?.stringValue ?? ""
                } else { value = "" }
                if !label.isEmpty || ["AXTextField", "AXTextArea"].contains(role) {
                    let id = result.elements.count
                    result.elements[id] = element
                    let clean = String(label.prefix(120)).replacingOccurrences(of: "\n", with: " ")
                    result.lines.append("\(id): \(role) \(clean) \(value)")
                }
            }
            if depth < 9, let children = attribute(element, kAXChildrenAttribute) as? [AXUIElement] {
                queue.append(contentsOf: children.prefix(200).map { ($0, depth + 1) })
            }
        }
        return result
    }

    func center(id: Int) -> CGPoint? {
        guard let element = elements[id],
              let pos = Self.attribute(element, kAXPositionAttribute),
              let size = Self.attribute(element, kAXSizeAttribute),
              CFGetTypeID(pos) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero
        var s = CGSize.zero
        guard AXValueGetValue(pos as! AXValue, .cgPoint, &p),
              AXValueGetValue(size as! AXValue, .cgSize, &s), s.width > 0, s.height > 0 else { return nil }
        return CGPoint(x: p.x + s.width / 2, y: p.y + s.height / 2)
    }

    func perform(_ action: String, id: Int, text: String?, pid: pid_t) -> Bool {
        guard AXIsProcessTrusted(), let element = elements[id] else { return false }
        var owner: pid_t = 0
        guard AXUIElementGetPid(element, &owner) == .success, owner == pid,
              (Self.attribute(element, kAXEnabledAttribute) as? Bool) != false else { return false }
        let role = Self.attribute(element, kAXRoleAttribute) as? String ?? ""
        let subrole = Self.attribute(element, kAXSubroleAttribute) as? String ?? ""
        guard subrole != "AXSecureTextField", role != "AXSecureTextField" else { return false }
        switch action {
        case "element_press":
            guard !["AXTextField", "AXTextArea"].contains(role) else { return false }
            return AXUIElementPerformAction(element, kAXPressAction as CFString) == .success
        case "element_focus":
            return AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success
        case "element_set":
            guard ["AXTextField", "AXTextArea"].contains(role), let text else { return false }
            return AXUIElementSetAttributeValue(element, kAXValueAttribute as CFString, text as CFString) == .success
        default: return false
        }
    }
}
