import AppKit
import Carbon

enum ShortcutAction: String, CaseIterable, Codable {
    case voice, rewrite, chat, screenshot, clipboard, areaScreenshot
    var title: String {
        switch self {
        case .voice: "Toggle continuous voice"
        case .rewrite: "Rewrite selection"
        case .chat: "Toggle floating chat"
        case .screenshot: "Capture screenshot"
        case .clipboard: "Show clipboard history"
        case .areaScreenshot: "Capture selected area"
        }
    }
    var id: UInt32 {
        switch self { case .voice: 1; case .rewrite: 2; case .chat: 3; case .screenshot: 5; case .clipboard: 6; case .areaScreenshot: 7 }
    }
    var defaultBinding: ShortcutBinding {
        switch self {
        case .voice: .init(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey))
        case .rewrite: .init(keyCode: UInt32(kVK_ANSI_R), modifiers: UInt32(cmdKey | shiftKey))
        case .chat: .init(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey))
        case .screenshot: .init(keyCode: UInt32(kVK_ANSI_5), modifiers: UInt32(controlKey | shiftKey))
        case .areaScreenshot: .init(keyCode: UInt32(kVK_ANSI_4), modifiers: UInt32(controlKey | shiftKey))
        case .clipboard: .init(keyCode: UInt32(kVK_ANSI_V), modifiers: UInt32(controlKey | optionKey))
        }
    }
}

struct ShortcutBinding: Codable, Equatable {
    let keyCode: UInt32
    let modifiers: UInt32

    init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }
    init?(event: NSEvent) {
        var flags: UInt32 = 0
        let mods = event.modifierFlags
        if mods.contains(.command) { flags |= UInt32(cmdKey) }
        if mods.contains(.control) { flags |= UInt32(controlKey) }
        if mods.contains(.option) { flags |= UInt32(optionKey) }
        if mods.contains(.shift) { flags |= UInt32(shiftKey) }
        guard flags & UInt32(cmdKey | controlKey | optionKey) != 0,
              Self.keyNames[UInt32(event.keyCode)] != nil else { return nil }
        self.init(keyCode: UInt32(event.keyCode), modifiers: flags)
    }
    var display: String {
        var result = ""
        if modifiers & UInt32(controlKey) != 0 { result += "⌃" }
        if modifiers & UInt32(optionKey) != 0 { result += "⌥" }
        if modifiers & UInt32(shiftKey) != 0 { result += "⇧" }
        if modifiers & UInt32(cmdKey) != 0 { result += "⌘" }
        return result + (Self.keyNames[keyCode] ?? "Key \(keyCode)")
    }

    private static let keyNames: [UInt32: String] = {
        let codes: [(Int, String)] = [
            (kVK_ANSI_A,"A"),(kVK_ANSI_B,"B"),(kVK_ANSI_C,"C"),(kVK_ANSI_D,"D"),
            (kVK_ANSI_E,"E"),(kVK_ANSI_F,"F"),(kVK_ANSI_G,"G"),(kVK_ANSI_H,"H"),
            (kVK_ANSI_I,"I"),(kVK_ANSI_J,"J"),(kVK_ANSI_K,"K"),(kVK_ANSI_L,"L"),
            (kVK_ANSI_M,"M"),(kVK_ANSI_N,"N"),(kVK_ANSI_O,"O"),(kVK_ANSI_P,"P"),
            (kVK_ANSI_Q,"Q"),(kVK_ANSI_R,"R"),(kVK_ANSI_S,"S"),(kVK_ANSI_T,"T"),
            (kVK_ANSI_U,"U"),(kVK_ANSI_V,"V"),(kVK_ANSI_W,"W"),(kVK_ANSI_X,"X"),
            (kVK_ANSI_Y,"Y"),(kVK_ANSI_Z,"Z"),(kVK_ANSI_0,"0"),(kVK_ANSI_1,"1"),
            (kVK_ANSI_2,"2"),(kVK_ANSI_3,"3"),(kVK_ANSI_4,"4"),(kVK_ANSI_5,"5"),
            (kVK_ANSI_6,"6"),(kVK_ANSI_7,"7"),(kVK_ANSI_8,"8"),(kVK_ANSI_9,"9"),
            (kVK_Space,"Space"),(kVK_Tab,"Tab"),(kVK_Return,"Return"),
            (kVK_LeftArrow,"←"),(kVK_RightArrow,"→"),(kVK_UpArrow,"↑"),(kVK_DownArrow,"↓"),
            (kVK_F1,"F1"),(kVK_F2,"F2"),(kVK_F3,"F3"),(kVK_F4,"F4"),(kVK_F5,"F5"),
            (kVK_F6,"F6"),(kVK_F7,"F7"),(kVK_F8,"F8"),(kVK_F9,"F9"),(kVK_F10,"F10"),
            (kVK_F11,"F11"),(kVK_F12,"F12")
        ]
        return Dictionary(uniqueKeysWithValues: codes.map { (UInt32($0.0), $0.1) })
    }()
}
