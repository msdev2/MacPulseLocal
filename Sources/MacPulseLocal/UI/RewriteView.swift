import AppKit
import ApplicationServices
import SwiftUI

@MainActor
private struct ClipboardSnapshot {
    let items: [[(NSPasteboard.PasteboardType, Data)]]
    init() {
        items = (NSPasteboard.general.pasteboardItems ?? []).map { item in
            item.types.compactMap { type in item.data(forType: type).map { (type, $0) } }
        }
    }
    func restore(ifUnchanged count: Int) {
        let board = NSPasteboard.general
        guard board.changeCount == count else { return }
        board.clearContents()
        let restored = items.map { pairs -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in pairs { item.setData(data, forType: type) }
            return item
        }
        if !restored.isEmpty { board.writeObjects(restored) }
    }
}

@MainActor
struct SelectedTextService {
    let element: AXUIElement?
    let pid: pid_t
    let range: CFRange?
    let text: String
    let screenBounds: CGRect?

    private static func selectionBounds(_ element: AXUIElement?, _ range: CFRange?) -> CGRect? {
        // A multiline selection's bounding box can cover unrelated text. Anchor
        // the popup to the end of the actual selection when AX supports it.
        if let range, range.length > 1,
           let end = boundsForRange(element, CFRange(location: range.location + range.length - 1, length: 1)) {
            return end
        }
        if let bounds = boundsForRange(element, range) { return bounds }
        guard let element, let primary = NSScreen.screens.first else { return nil }
        var marker: CFTypeRef?, result: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, "AXSelectedTextMarkerRange" as CFString, &marker) == .success,
              let marker,
              AXUIElementCopyParameterizedAttributeValue(element, "AXBoundsForTextMarkerRange" as CFString, marker, &result) == .success,
              let result, CFGetTypeID(result) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(unsafeBitCast(result, to: AXValue.self), .cgRect, &rect),
              rect.width > 0, rect.height > 0 else { return nil }
        return CGRect(x: rect.minX, y: primary.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func boundsForRange(_ element: AXUIElement?, _ range: CFRange?) -> CGRect? {
        guard let element, var range, let parameter = AXValueCreate(.cfRange, &range) else { return nil }
        var result: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, kAXBoundsForRangeParameterizedAttribute as CFString,
                                                        parameter, &result) == .success,
              let result, CFGetTypeID(result) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(unsafeBitCast(result, to: AXValue.self), .cgRect, &rect),
              rect.width > 0, rect.height > 0, let primary = NSScreen.screens.first else { return nil }
        return CGRect(x: rect.minX, y: primary.frame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    private static func elementBounds(_ element: AXUIElement?) -> CGRect? {
        guard let element, let primary = NSScreen.screens.first else { return nil }
        var position: CFTypeRef?, size: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &position) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size) == .success,
              let position, let size, CFGetTypeID(position) == AXValueGetTypeID(),
              CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero, extent = CGSize.zero
        guard AXValueGetValue(unsafeBitCast(position, to: AXValue.self), .cgPoint, &point),
              AXValueGetValue(unsafeBitCast(size, to: AXValue.self), .cgSize, &extent),
              extent.width > 0, extent.height > 0 else { return nil }
        return CGRect(x: point.x, y: primary.frame.maxY - point.y - extent.height,
                      width: extent.width, height: extent.height)
    }

    static func applicationBounds(_ pid: pid_t?) -> CGRect? {
        guard let pid, let primary = NSScreen.screens.first,
              let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return nil }
        for window in windows where (window[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value == pid &&
            (window[kCGWindowLayer as String] as? NSNumber)?.intValue == 0 {
            if let dict = window[kCGWindowBounds as String] as? NSDictionary,
               let rect = CGRect(dictionaryRepresentation: dict), rect.width > 80, rect.height > 60 {
                return CGRect(x: rect.midX, y: primary.frame.maxY - rect.midY, width: 1, height: 1)
            }
        }
        return nil
    }

    private static func selectedText(_ element: AXUIElement?) -> String? {
        guard let element else { return nil }
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextAttribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    private static func key(_ code: CGKeyCode) {
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)
            event?.flags = .maskCommand
            event?.post(tap: .cghidEventTap)
        }
    }

    private static func copySelection() async -> String? {
        let board = NSPasteboard.general
        let saved = ClipboardSnapshot()
        let before = board.changeCount
        key(8) // Command-C
        for _ in 0..<20 {
            try? await Task.sleep(nanoseconds: 50_000_000)
            if board.changeCount != before {
                let count = board.changeCount
                let text = board.string(forType: .string)
                saved.restore(ifUnchanged: count)
                return text
            }
        }
        return nil
    }

    static func capture(allowCopy: Bool = true) async -> SelectedTextService? {
        guard AXIsProcessTrusted(), let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let system = AXUIElementCreateSystemWide()
        var focused: CFTypeRef?
        var element: AXUIElement?
        if AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focused) == .success,
           let focused, CFGetTypeID(focused) == AXUIElementGetTypeID() {
            let candidate = unsafeBitCast(focused, to: AXUIElement.self)
            var owner: pid_t = 0
            if AXUIElementGetPid(candidate, &owner) == .success && owner == app.processIdentifier { element = candidate }
        }
        if let element {
            var subrole: CFTypeRef?
            AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
            if subrole as? String == "AXSecureTextField" { return nil }
        }
        var range: CFRange?
        if let element {
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &value) == .success,
               let value, CFGetTypeID(value) == AXValueGetTypeID() {
                var selected = CFRange()
                if AXValueGetValue(unsafeBitCast(value, to: AXValue.self), .cfRange, &selected), selected.length > 0 {
                    range = selected
                }
            }
        }
        let text: String?
        if let selected = selectedText(element), !selected.isEmpty { text = selected }
        else if allowCopy { text = await copySelection() }
        else { return nil }
        guard let text, !text.isEmpty, NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else { return nil }
        return Self(element: element, pid: app.processIdentifier, range: range, text: text,
                    screenBounds: selectionBounds(element, range))
    }

    func replace(with replacement: String) async -> Bool {
        guard !replacement.isEmpty, AXIsProcessTrusted(),
              let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else { return false }
        app.activate(options: [])
        for _ in 0..<20 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { break }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        guard NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return false }
        if let element {
            var owner: pid_t = 0
            guard AXUIElementGetPid(element, &owner) == .success, owner == pid else { return false }
            var subrole: CFTypeRef?
            AXUIElementCopyAttributeValue(element, kAXSubroleAttribute as CFString, &subrole)
            guard subrole as? String != "AXSecureTextField" else { return false }
            _ = AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            if let range {
                var range = range
                if let value = AXValueCreate(.cfRange, &range) {
                    _ = AXUIElementSetAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, value)
                }
            }
        }
        try? await Task.sleep(nanoseconds: 100_000_000)
        let current: String?
        if let selected = Self.selectedText(element), !selected.isEmpty { current = selected }
        else { current = await Self.copySelection() }
        guard current == text, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { return false }
        if let element, Self.selectedText(element) == text,
           AXUIElementSetAttributeValue(element, kAXSelectedTextAttribute as CFString, replacement as CFString) == .success {
            return true
        }
        if let element {
            var focused: CFTypeRef?
            guard AXUIElementCopyAttributeValue(AXUIElementCreateSystemWide(), kAXFocusedUIElementAttribute as CFString, &focused) == .success,
                  let focused, CFEqual(focused, element) else { return false }
        }
        let board = NSPasteboard.general
        let saved = ClipboardSnapshot()
        board.clearContents()
        guard board.setString(replacement, forType: .string) else { return false }
        let count = board.changeCount
        Self.key(9) // Command-V
        try? await Task.sleep(nanoseconds: 500_000_000)
        saved.restore(ifUnchanged: count)
        return true
    }
}

private enum RewriteTone: String, CaseIterable {
    case professional = "Professional", natural = "Natural", friendly = "Friendly", grammar = "Fix grammar"
}
private enum RewriteLength: String, CaseIterable {
    case same = "Same length", shorter = "Shorter", detailed = "More detailed"
}
private enum RewriteLanguage: String, CaseIterable {
    case automatic = "Original language", english = "English", hindi = "Hindi", hinglish = "Hinglish"
    var instruction: String {
        switch self {
        case .automatic: "Preserve the original language and script."
        case .english: "Write in English."
        case .hindi: "Write in Hindi using Devanagari."
        case .hinglish: "Write in natural Roman Hindi mixed with English (Hinglish)."
        }
    }
}

struct RewriteView: View {
    let selection: SelectedTextService?
    let ollama: OllamaClient
    let hideForReplacement: () -> Void
    let restoreAfterFailure: () -> Void
    let close: () -> Void
    @State private var source = ""
    @State private var result = ""
    @State private var message = ""
    @State private var busy = false
    @State private var replacing = false
    @State private var started = false
    @State private var tone = RewriteTone.professional
    @State private var length = RewriteLength.same
    @State private var language = RewriteLanguage.automatic
    @State private var instruction = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                Image(systemName: "sparkles").font(.title3.bold()).foregroundStyle(.indigo)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Rewrite").font(.system(.title3, design: .rounded).bold())
                    Text("Selected text ko polish karein.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: close) { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }
                    .buttonStyle(.plain).pointerCursor().help("Close")
            }
            Divider()
            Text(selection == nil ? "Original text" : "Original (selected)").font(.caption.bold())
            if selection != nil {
                Text(source).font(.callout).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                    .padding(9).background(.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
            } else {
                TextField("Text enter karein", text: $source, axis: .vertical).lineLimit(2...3)
                    .textFieldStyle(.plain).workspaceInput()
            }
            HStack(alignment: .top, spacing: 8) {
                WorkspaceMenu(title: "Rewrite as", selection: $tone, options: RewriteTone.allCases, display: { $0.rawValue })
                WorkspaceMenu(title: "Length", selection: $length, options: RewriteLength.allCases, display: { $0.rawValue })
            }.disabled(busy)
            WorkspaceMenu(title: "Output language", selection: $language, options: RewriteLanguage.allCases, display: { $0.rawValue })
                .disabled(busy)
            HStack {
                Text("Rewritten text").font(.caption.bold())
                Spacer()
                if busy { ProgressView().controlSize(.small) }
            }
            TextField("Rewrite yahan dikhega", text: $result, axis: .vertical)
                .textFieldStyle(.plain).lineLimit(3...4).workspaceInput()
                .frame(maxWidth: .infinity, alignment: .leading)
            if !message.isEmpty { Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            HStack {
                Button { generate() } label: { Label("Regenerate", systemImage: "arrow.clockwise") }
                    .disabled(busy || source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                Spacer()
                if selection != nil {
                    Button("Update selected text") { replace() }
                        .buttonStyle(PremiumButtonStyle(prominent: true)).disabled(result.isEmpty || busy || replacing)
                } else {
                    Button("Copy") { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(result, forType: .string) }
                        .disabled(result.isEmpty)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(.indigo.opacity(0.35), lineWidth: 1.2))
        .onAppear {
            if !started {
                started = true
                source = selection?.text ?? ""
                if selection != nil { generate() }
            }
        }
    }

    private func replace() {
        guard let selection else { return }
        replacing = true
        hideForReplacement()
        Task { @MainActor in
            defer { replacing = false }
            if await selection.replace(with: result) { close() }
            else {
                message = "Original selection verify nahi hui. Text copy karke manually paste karein."
                restoreAfterFailure()
            }
        }
    }

    private func generate() {
        let original = source
        let style = tone.rawValue
        let size = length.rawValue
        let outputLanguage = language.instruction
        let extra = instruction
        busy = true
        message = ""
        Task { @MainActor in
            defer { busy = false }
            do {
                let input = String(decoding: try JSONEncoder().encode(original), as: UTF8.self)
                let raw = try await ollama.generate(prompt: """
                Rewrite the supplied text. Tone: \(style). Length: \(size).
                \(outputLanguage)
                Return one version only, as JSON {"text":"..."} with no explanation.
                Additional instruction: \(extra)
                Text: \(input)
                """)
                struct Reply: Decodable { let text: String }
                guard let reply = try? JSONDecoder().decode(Reply.self, from: Data(raw.utf8)),
                      !reply.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw OllamaError.invalidResponse }
                result = reply.text
            } catch { message = error.localizedDescription }
        }
    }
}

enum RewritePointerEdge {
    case top, bottom, leading, trailing
}

struct RewritePopupShell<Content: View>: View {
    let edge: RewritePointerEdge
    let pointer: CGFloat
    var showsPointer = true
    @ViewBuilder var content: Content

    var body: some View {
        GeometryReader { geo in
            content
                .padding(edge == .top ? .top : edge == .bottom ? .bottom : edge == .leading ? .leading : .trailing, showsPointer ? 9 : 0)
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                .overlay {
                    if showsPointer {
                    PointerTriangle(edge: edge)
                        .fill(.regularMaterial)
                        .overlay { PointerTriangle(edge: edge).stroke(.indigo.opacity(0.35), lineWidth: 1) }
                        .frame(width: edge == .top || edge == .bottom ? 18 : 10,
                               height: edge == .top || edge == .bottom ? 10 : 18)
                        .position(x: edge == .leading ? 5 : edge == .trailing ? geo.size.width - 5 : pointer,
                                  y: edge == .top ? 5 : edge == .bottom ? geo.size.height - 5 : pointer)
                        .allowsHitTesting(false)
                    }
                }
        }
    }
}

private struct PointerTriangle: Shape {
    let edge: RewritePointerEdge
    func path(in rect: CGRect) -> Path {
        let points: [CGPoint]
        switch edge {
        case .top: points = [.init(x: rect.midX, y: 0), .init(x: rect.maxX, y: rect.maxY), .init(x: 0, y: rect.maxY)]
        case .bottom: points = [.init(x: 0, y: 0), .init(x: rect.maxX, y: 0), .init(x: rect.midX, y: rect.maxY)]
        case .leading: points = [.init(x: 0, y: rect.midY), .init(x: rect.maxX, y: 0), .init(x: rect.maxX, y: rect.maxY)]
        case .trailing: points = [.init(x: 0, y: 0), .init(x: rect.maxX, y: rect.midY), .init(x: 0, y: rect.maxY)]
        }
        var path = Path()
        path.addLines(points)
        path.closeSubpath()
        return path
    }
}
