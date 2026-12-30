import AppKit
import SwiftUI
import UniformTypeIdentifiers
import CoreText
import CoreImage

private extension Notification.Name {
    static let editorUndo = Notification.Name("MacPulseEditorUndo")
    static let editorRedo = Notification.Name("MacPulseEditorRedo")
    static let editorCopy = Notification.Name("MacPulseEditorCopy")
    static let editorPaste = Notification.Name("MacPulseEditorPaste")
    static let editorSave = Notification.Name("MacPulseEditorSave")
    static let editorOpen = Notification.Name("MacPulseEditorOpen")
    static let editorDelete = Notification.Name("MacPulseEditorDelete")
}

private final class EditorWindow: NSWindow {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        if !(firstResponder is NSTextView), flags.contains(.command),
           !flags.contains(.option), !flags.contains(.control),
           let key = event.charactersIgnoringModifiers?.lowercased() {
            let name: Notification.Name?
            if key == "z" { name = flags.contains(.shift) ? .editorRedo : .editorUndo }
            else if key == "y" && !flags.contains(.shift) { name = .editorRedo }
            else if !flags.contains(.shift) {
                switch key {
                case "c": name = .editorCopy
                case "v": name = .editorPaste
                case "s": name = .editorSave
                case "o": name = .editorOpen
                default: name = nil
                }
            } else { name = nil }
            if let name {
                NotificationCenter.default.post(name: name, object: self)
                return true
            }
        }
        return super.performKeyEquivalent(with: event)
    }
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
    override func cancelOperation(_ sender: Any?) { orderOut(nil) }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 || (event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "w") {
            orderOut(nil)
        } else if event.keyCode == 51 && !(firstResponder is NSTextView) {
            NotificationCenter.default.post(name: .editorDelete, object: self)
        } else { super.keyDown(with: event) }
    }
}

private struct EditorDragHandle: NSViewRepresentable {
    final class Handle: NSView {
        override func mouseDown(with event: NSEvent) { window?.performDrag(with: event) }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    }
    func makeNSView(context: Context) -> Handle { Handle() }
    func updateNSView(_ view: Handle, context: Context) {}
}

@MainActor
final class ScreenshotEditorController {
    private var window: NSWindow?

    func open(_ image: NSImage, apply: ((NSImage) -> Void)?, screenAI: @escaping (NSImage) -> Void) {
        var bounds = CGRect(origin: .zero, size: image.size)
        guard let cg = image.cgImage(forProposedRect: &bounds, context: nil, hints: nil) else { return }
        if window == nil {
            let w = EditorWindow(contentRect: NSRect(x: 0, y: 0, width: 980, height: 720),
                             styleMask: [.borderless, .resizable], backing: .buffered, defer: false)
            w.title = "Screenshot Editor"
            w.minSize = NSSize(width: 640, height: 440)
            w.isReleasedWhenClosed = false
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = true
            w.center()
            window = w
        }
        guard let window else { return }
        let host = NSHostingView(rootView: ScreenshotEditorView(
            initial: cg, apply: apply, screenAI: { image in
                window.orderOut(nil)
                screenAI(image)
            }))
        host.wantsLayer = true
        host.layer?.cornerRadius = 12
        host.layer?.masksToBounds = true
        window.contentView = host
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }
}

private enum EditTool: String, CaseIterable {
    case crop = "Crop", pen = "Draw", highlight = "Highlight", arrow = "Arrow"
    case rectangle = "Rectangle", ellipse = "Ellipse", line = "Line", text = "Text", redact = "Redact"
    var icon: String {
        switch self {
        case .crop: "crop"
        case .pen: "pencil.tip"
        case .highlight: "highlighter"
        case .arrow: "arrow.up.right"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        case .line: "line.diagonal"
        case .text: "textformat"
        case .redact: "eye.slash"
        }
    }
}

private struct EditorLayer: Identifiable {
    let id = UUID()
    let image: CGImage
    let text: String?
    var frame: CGRect  // Pixels, measured from the canvas top left.
}

private struct EditorSnapshot {
    let image: CGImage
    let layers: [EditorLayer]
}

private struct ScreenshotEditorView: View {
    let apply: ((NSImage) -> Void)?
    let screenAI: (NSImage) -> Void
    @State private var image: CGImage
    @State private var undo: [EditorSnapshot] = []
    @State private var redo: [EditorSnapshot] = []
    @State private var layers: [EditorLayer] = []
    @State private var selectedLayer: UUID?
    @State private var layerStart: CGRect?
    @State private var extendPopover = false
    @State private var extendLeft = 0
    @State private var extendRight = 100
    @State private var extendTop = 0
    @State private var extendBottom = 0
    @State private var dropping = false
    @State private var tool: EditTool
    @State private var toolEnabled: Bool
    @State private var color = Color.red
    @State private var thickness = 4.0
    @State private var text = ""
    @State private var points: [CGPoint] = []
    @State private var cropRect: CGRect?
    @State private var zoom = 1.0
    @State private var notice = ""
    @State private var pendingText: CGPoint?
    @State private var cropStart: CGRect?
    @State private var cropHandle = ""
    @State private var textSize = 32.0
    @FocusState private var textFocused: Bool

    init(initial: CGImage, apply: ((NSImage) -> Void)?, screenAI: @escaping (NSImage) -> Void) {
        _image = State(initialValue: initial)
        let saved = UserDefaults.standard.string(forKey: "screenshotEditorTool")
        let selected = saved.flatMap(EditTool.init(rawValue:))
        _tool = State(initialValue: selected ?? .crop)
        _toolEnabled = State(initialValue: selected != nil)
        if selected == .crop {
            _cropRect = State(initialValue: CGRect(x: 0.08, y: 0.08, width: 0.84, height: 0.84))
        }
        self.apply = apply
        self.screenAI = screenAI
    }

    private var output: NSImage { NSImage(cgImage: flattened(), size: .zero) }
    private var snapshot: EditorSnapshot { EditorSnapshot(image: image, layers: layers) }

    private func flattened() -> CGImage {
        guard !layers.isEmpty,
              let ctx = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        for layer in layers {
            let r = layer.frame
            ctx.draw(layer.image, in: CGRect(x: r.minX, y: CGFloat(image.height) - r.maxY,
                                             width: r.width, height: r.height))
        }
        return ctx.makeImage() ?? image
    }

    private func remember() {
        undo.append(snapshot)
        if undo.count > 20 { undo.removeFirst() }
        redo = []
    }

    private func restore(_ state: EditorSnapshot) {
        image = state.image; layers = state.layers; selectedLayer = nil
        cropRect = nil; points = []; layerStart = nil
    }
    private var colorNS: NSColor { NSColor(color).usingColorSpace(.deviceRGB) ?? .red }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button { undoEdit() } label: { Image(systemName: "arrow.uturn.backward") }
                    .keyboardShortcut("z", modifiers: .command).disabled(undo.isEmpty).help("Undo (⌘Z)")
                Button { redoEdit() } label: { Image(systemName: "arrow.uturn.forward") }
                    .keyboardShortcut("z", modifiers: [.command, .shift]).disabled(redo.isEmpty).help("Redo (⇧⌘Z)")
                Button { redoEdit() } label: { Color.clear.frame(width: 0, height: 0) }
                    .keyboardShortcut("y", modifiers: .command).disabled(redo.isEmpty).accessibilityHidden(true)
                Spacer()
                Label("Screenshot", systemImage: "photo.on.rectangle")
                    .font(.system(size: 13, weight: .semibold))
                    .padding(.horizontal, 24).padding(.vertical, 5)
                    .background(EditorDragHandle())
                Spacer()
                if let apply { Button("Apply") { apply(output); notice = "Changes applied." } }
                Button { copy() } label: { Label("Copy", systemImage: "doc.on.clipboard") }.help("Copy (⌘C)")
                Button { pasteClipboard() } label: { Image(systemName: "clipboard") }.help("Paste overlay (⌘V)")
                Button { save() } label: { Label("Save", systemImage: "square.and.arrow.down") }.help("Save locally (⌘S)")
                Button { screenAI(output) } label: { Image(systemName: "sparkles") }.help("Open in Screen AI (⌘O)")
            }.padding(.horizontal, 12).padding(.vertical, 8)
            .buttonStyle(.bordered).tint(.white)
            .foregroundStyle(.white).background(
                LinearGradient(colors: [Color(red: 0.19, green: 0.20, blue: 0.29), Color(red: 0.12, green: 0.13, blue: 0.20)],
                               startPoint: .topLeading, endPoint: .bottomTrailing))
            GeometryReader { geo in
                let fit = min(max(1, geo.size.width) / CGFloat(image.width),
                              max(1, geo.size.height) / CGFloat(image.height))
                let size = CGSize(width: CGFloat(image.width) * fit * zoom, height: CGFloat(image.height) * fit * zoom)
                ScrollView([.horizontal, .vertical]) {
                    ZStack(alignment: .topLeading) {
                        imageCanvas(size: size)
                        ForEach(layers) { layer in
                            layerView(layer, canvas: size)
                        }
                    }
                    .frame(width: size.width, height: size.height, alignment: .topLeading)
                    .coordinateSpace(name: "editorCanvas")
                    .onDrop(of: [.fileURL, .image, .text], isTargeted: $dropping) { providers, location in
                        acceptDrop(providers, at: CGPoint(x: location.x / max(1, size.width) * CGFloat(image.width),
                                                         y: location.y / max(1, size.height) * CGFloat(image.height)))
                    }
                    .overlay { if dropping { Rectangle().strokeBorder(.indigo, lineWidth: 2).allowsHitTesting(false) } }
                    .frame(width: max(geo.size.width, size.width), height: max(geo.size.height, size.height))
                }.background(Color(red: 0.075, green: 0.085, blue: 0.12))
            }
            HStack(spacing: 7) {
                ForEach(EditTool.allCases, id: \.self) { item in
                    Button {
                        let enable = !(toolEnabled && tool == item)
                        tool = item; toolEnabled = enable; points = []; cropRect = nil; pendingText = nil
                        if enable { UserDefaults.standard.set(item.rawValue, forKey: "screenshotEditorTool") }
                        else { UserDefaults.standard.removeObject(forKey: "screenshotEditorTool") }
                        if enable && item == .crop { cropRect = CGRect(x: 0.08, y: 0.08, width: 0.84, height: 0.84) }
                    } label: {
                        Image(systemName: item.icon).font(.system(size: 17, weight: .medium))
                            .frame(width: 33, height: 30)
                            .background(toolEnabled && tool == item ? Color.indigo : Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 7))
                    }.buttonStyle(.plain).help(item.rawValue).pointerCursor()
                }
                Divider().frame(height: 22).overlay(.white.opacity(0.3))
                Button { extendPopover.toggle() } label: { Image(systemName: "arrow.up.left.and.arrow.down.right") }
                    .help("Extend canvas")
                    .popover(isPresented: $extendPopover) { extendControls }
                ColorPicker("Color", selection: $color, supportsOpacity: false).labelsHidden().frame(width: 28)
                if tool == .text {
                    Slider(value: $textSize, in: 12...120).frame(width: 80).help("Text size")
                } else {
                    Slider(value: $thickness, in: 1...18).frame(width: 80).help("Stroke width")
                }
                if toolEnabled && tool == .crop {
                    Button("Crop") { applyCrop() }.disabled(cropRect == nil)
                }
                Spacer(minLength: 4)
                Button { zoom = max(1, zoom - 0.5) } label: { Image(systemName: "minus.magnifyingglass") }
                Text("\(Int(zoom * 100))%").font(.caption.monospacedDigit())
                Button { zoom = min(4, zoom + 0.5) } label: { Image(systemName: "plus.magnifyingglass") }
                Button("Fit") { zoom = 1 }
            }.foregroundStyle(.white).padding(10).background(LinearGradient(colors: [Color(red: 0.17, green: 0.18, blue: 0.26), Color(red: 0.11, green: 0.12, blue: 0.18)],
                                                                    startPoint: .top, endPoint: .bottom))
        }
        .frame(minWidth: 620, minHeight: 420)
        .buttonStyle(.bordered)
        .onReceive(NotificationCenter.default.publisher(for: .editorUndo)) { _ in undoEdit() }
        .onReceive(NotificationCenter.default.publisher(for: .editorRedo)) { _ in redoEdit() }
        .onReceive(NotificationCenter.default.publisher(for: .editorCopy)) { _ in copy() }
        .onReceive(NotificationCenter.default.publisher(for: .editorPaste)) { _ in pasteClipboard() }
        .onReceive(NotificationCenter.default.publisher(for: .editorSave)) { _ in save() }
        .onReceive(NotificationCenter.default.publisher(for: .editorOpen)) { _ in screenAI(output) }
        .onReceive(NotificationCenter.default.publisher(for: .editorDelete)) { _ in deleteLayer() }
    }

    private func layerView(_ layer: EditorLayer, canvas: CGSize) -> some View {
        let sx = canvas.width / CGFloat(image.width)
        let sy = canvas.height / CGFloat(image.height)
        let r = layer.frame
        return Image(decorative: layer.image, scale: 1).resizable()
            .frame(width: r.width * sx, height: r.height * sy)
            .overlay {
                if selectedLayer == layer.id {
                    Rectangle().strokeBorder(.indigo, lineWidth: 1)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if selectedLayer == layer.id {
                    Circle().fill(.white).overlay { Circle().strokeBorder(.indigo, lineWidth: 2) }
                        .frame(width: 12, height: 12).offset(x: 4, y: 4)
                        .highPriorityGesture(DragGesture(coordinateSpace: .named("editorCanvas")).onChanged { value in
                            if layerStart == nil { remember(); layerStart = r }
                            guard let start = layerStart else { return }
                            let width = min(CGFloat(image.width) - start.minX,
                                            max(12, start.width + value.translation.width / max(0.01, sx)))
                            let height = max(1, width * start.height / max(1, start.width))
                            let scale = min(1, (CGFloat(image.height) - start.minY) / height)
                            updateLayer(layer.id, frame: CGRect(x: start.minX, y: start.minY,
                                width: width * scale, height: height * scale))
                        }.onEnded { _ in layerStart = nil })
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(coordinateSpace: .named("editorCanvas")).onChanged { value in
                if layerStart == nil { remember(); layerStart = r; selectedLayer = layer.id }
                guard let start = layerStart else { return }
                let x = min(max(0, start.minX + value.translation.width / max(0.01, sx)), CGFloat(image.width) - start.width)
                let y = min(max(0, start.minY + value.translation.height / max(0.01, sy)), CGFloat(image.height) - start.height)
                updateLayer(layer.id, frame: CGRect(x: x, y: y, width: start.width, height: start.height))
            }.onEnded { _ in layerStart = nil; selectedLayer = layer.id })
            .position(x: r.midX * sx, y: r.midY * sy)
    }

    private func updateLayer(_ id: UUID, frame: CGRect) {
        if let index = layers.firstIndex(where: { $0.id == id }) { layers[index].frame = frame }
    }

    private func deleteLayer() {
        guard let selectedLayer, layers.contains(where: { $0.id == selectedLayer }) else { return }
        remember(); layers.removeAll { $0.id == selectedLayer }; self.selectedLayer = nil
    }

    private func cgImage(_ source: NSImage) -> CGImage? {
        var rect = CGRect(origin: .zero, size: source.size)
        return source.cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    private func textImage(_ value: String) -> CGImage? {
        let text = String(value.prefix(4000))
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 32, weight: .medium),
                                                         .foregroundColor: colorNS]
        let attributed = NSAttributedString(string: text, attributes: attributes)
        let measured = attributed.boundingRect(with: NSSize(width: 800, height: 1600),
                                               options: [.usesLineFragmentOrigin, .usesFontLeading])
        let size = NSSize(width: max(1, ceil(measured.width) + 16), height: max(1, ceil(measured.height) + 16))
        let result = NSImage(size: size, flipped: true) { _ in
            attributed.draw(with: NSRect(x: 8, y: 8, width: size.width - 16, height: size.height - 16),
                            options: [.usesLineFragmentOrigin, .usesFontLeading])
            return true
        }
        return cgImage(result)
    }

    private func addLayer(_ bitmap: CGImage, text: String? = nil, at point: CGPoint? = nil) {
        let w = CGFloat(image.width), h = CGFloat(image.height)
        let scale = min(1, min(w * 0.6 / CGFloat(bitmap.width), h * 0.6 / CGFloat(bitmap.height)))
        let width = CGFloat(bitmap.width) * scale, height = CGFloat(bitmap.height) * scale
        let x = min(max(0, point?.x ?? (w - width) / 2), w - width)
        let y = min(max(0, point?.y ?? (h - height) / 2), h - height)
        let layer = EditorLayer(image: bitmap, text: text, frame: CGRect(x: x, y: y, width: width, height: height))
        remember(); layers.append(layer); selectedLayer = layer.id
        toolEnabled = false; cropRect = nil
        notice = "Overlay added. Drag to move or use the corner to resize."
    }

    private func pasteClipboard() {
        let board = NSPasteboard.general
        if let urls = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           let url = urls.first {
            if let image = NSImage(contentsOf: url), let bitmap = cgImage(image) { addLayer(bitmap); return }
            if let text = try? String(contentsOf: url, encoding: .utf8), let bitmap = textImage(text) {
                addLayer(bitmap, text: text); return
            }
        }
        if let source = NSImage(pasteboard: board), let bitmap = cgImage(source) { addLayer(bitmap); return }
        if let text = board.string(forType: .string), let bitmap = textImage(text) { addLayer(bitmap, text: text); return }
        notice = "Clipboard has no supported image or text."
    }

    private func acceptDrop(_ providers: [NSItemProvider], at point: CGPoint) -> Bool {
        guard let provider = providers.first else { return false }
        let type: UTType
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) { type = .fileURL }
        else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) { type = .image }
        else if provider.hasItemConformingToTypeIdentifier(UTType.text.identifier) { type = .text }
        else { return false }
        provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
            guard let data else { return }
            Task { @MainActor in
                if type == .fileURL, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    if let source = NSImage(contentsOf: url), let bitmap = cgImage(source) { addLayer(bitmap, at: point); return }
                    if let text = try? String(contentsOf: url, encoding: .utf8), let bitmap = textImage(text) {
                        addLayer(bitmap, text: text, at: point); return
                    }
                }
                if let source = NSImage(data: data), let bitmap = cgImage(source) { addLayer(bitmap, at: point); return }
                if let text = String(data: data, encoding: .utf8), let bitmap = textImage(text) {
                    addLayer(bitmap, text: text, at: point)
                }
            }
        }
        return true
    }

    private var extendControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Extend canvas").font(.headline)
            Text("Add transparent space in pixels.").font(.caption).foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                GridRow { Text("Left"); TextField("0", value: $extendLeft, format: .number) }
                GridRow { Text("Right"); TextField("0", value: $extendRight, format: .number) }
                GridRow { Text("Top"); TextField("0", value: $extendTop, format: .number) }
                GridRow { Text("Bottom"); TextField("0", value: $extendBottom, format: .number) }
            }.textFieldStyle(.roundedBorder).frame(width: 170)
            Button("Extend") { extendCanvas() }.buttonStyle(.borderedProminent)
        }.padding(16)
    }

    private func extendCanvas() {
        let l = max(0, min(8000, extendLeft)), r = max(0, min(8000, extendRight))
        let t = max(0, min(8000, extendTop)), b = max(0, min(8000, extendBottom))
        let w = image.width + l + r, h = image.height + t + b
        guard (l + r + t + b) > 0, w <= 16000, h <= 16000, w * h <= 100_000_000,
              let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                   space: CGColorSpaceCreateDeviceRGB(),
                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.draw(image, in: CGRect(x: l, y: b, width: image.width, height: image.height))
        guard let next = ctx.makeImage() else { return }
        remember(); image = next
        for index in layers.indices { layers[index].frame = layers[index].frame.offsetBy(dx: CGFloat(l), dy: CGFloat(t)) }
        extendPopover = false; notice = "Canvas extended."
    }

    private func imageCanvas(size: CGSize) -> some View {
        ZStack(alignment: .topLeading) {
            Image(decorative: image, scale: 1).resizable().frame(width: size.width, height: size.height)
            Canvas { context, canvasSize in
                let visible = points.map { CGPoint(x: $0.x * canvasSize.width, y: $0.y * canvasSize.height) }
                if tool == .crop, let rect = cropRect {
                    let r = CGRect(x: rect.minX * canvasSize.width, y: rect.minY * canvasSize.height,
                                   width: rect.width * canvasSize.width, height: rect.height * canvasSize.height)
                    var shade = Path(CGRect(origin: .zero, size: canvasSize))
                    shade.addRect(r)
                    context.fill(shade, with: .color(.black.opacity(0.48)), style: FillStyle(eoFill: true))
                    context.stroke(Path(r), with: .color(.white), lineWidth: 1.5)
                    for fraction in [1.0/3, 2.0/3] {
                        var grid = Path()
                        grid.move(to: CGPoint(x: r.minX + r.width * fraction, y: r.minY))
                        grid.addLine(to: CGPoint(x: r.minX + r.width * fraction, y: r.maxY))
                        grid.move(to: CGPoint(x: r.minX, y: r.minY + r.height * fraction))
                        grid.addLine(to: CGPoint(x: r.maxX, y: r.minY + r.height * fraction))
                        context.stroke(grid, with: .color(.white.opacity(0.45)), lineWidth: 1)
                    }
                    for x in [r.minX, r.maxX] {
                        for y in [r.minY, r.maxY] {
                            context.fill(Path(roundedRect: CGRect(x: x-5, y: y-5, width: 10, height: 10), cornerRadius: 2), with: .color(.white))
                        }
                    }
                } else if visible.count > 1 {
                    let path = previewPath(visible, tool: tool)
                    if tool == .redact { context.fill(path, with: .color(.gray.opacity(0.55))) }
                    else if tool == .highlight { context.stroke(path, with: .color(color.opacity(0.35)), style: StrokeStyle(lineWidth: thickness * 3, lineCap: .round, lineJoin: .round)) }
                    else { context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: thickness, lineCap: .round, lineJoin: .round)) }
                }
            }.allowsHitTesting(false)
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { value in
            guard toolEnabled else { return }
            let p = normalized(value.location, size)
            if tool == .crop {
                let start = normalized(value.startLocation, size)
                if cropStart == nil {
                    cropStart = cropRect ?? .zero
                    cropHandle = handle(at: start, size: size)
                }
                if let base = cropStart {
                    cropRect = adjustedCrop(base, start: start, end: p, handle: cropHandle)
                }
                return
            }
            if points.isEmpty { points = [normalized(value.startLocation, size)] }
            if tool == .pen || tool == .highlight { points.append(p) }
            else if points.count == 1 { points.append(p) } else { points[1] = p }
        }.onEnded { value in
            guard toolEnabled else { return }
            let end = normalized(value.location, size)
            if tool == .text {
                if let p = pendingText, !text.isEmpty { commitText(at: p) }
                pendingText = end; text = ""
            } else if tool == .crop {
                cropStart = nil; cropHandle = ""
            } else if !points.isEmpty {
                if tool == .pen || tool == .highlight { points.append(end) }
                else { points = [points[0], end] }
                if points.count > 1 { render(points, on: flattened()) }
            }
            points = []
        })
        .overlay(alignment: .topLeading) {
            if let p = pendingText, tool == .text {
                TextField("Type text, then Return", text: $text)
                    .textFieldStyle(.roundedBorder).frame(width: 190)
                    .focused($textFocused)
                    .onAppear { textFocused = true }
                    .onSubmit { commitText() }
                    .onExitCommand { pendingText = nil; text = "" }
                    .position(x: min(max(p.x * size.width + 90, 95), max(95, size.width - 95)),
                              y: min(max(p.y * size.height + 15, 15), max(15, size.height - 15)))
            }
        }
    }

    private func commitText(at point: CGPoint? = nil) {
        guard let p = point ?? pendingText, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        render([p], on: flattened())
        pendingText = nil; text = ""
    }
    private func handle(at p: CGPoint, size: CGSize) -> String {
        guard let r = cropRect else { return "new" }
        let dx = 12 / max(1, size.width), dy = 12 / max(1, size.height)
        for (name, x, y) in [("tl", r.minX, r.minY), ("tr", r.maxX, r.minY),
                              ("bl", r.minX, r.maxY), ("br", r.maxX, r.maxY)] {
            if abs(p.x-x) < dx && abs(p.y-y) < dy { return name }
        }
        return r.contains(p) ? "move" : "new"
    }
    private func adjustedCrop(_ r: CGRect, start: CGPoint, end: CGPoint, handle: String) -> CGRect {
        if handle == "new" { return rect(start, end) }
        if handle == "move" {
            return r.offsetBy(dx: min(max(end.x-start.x, -r.minX), 1-r.maxX),
                              dy: min(max(end.y-start.y, -r.minY), 1-r.maxY))
        }
        let x = handle.hasSuffix("l") ? r.maxX : r.minX
        let y = handle.hasPrefix("t") ? r.maxY : r.minY
        return rect(CGPoint(x: x, y: y), end)
    }
    private func normalized(_ p: CGPoint, _ size: CGSize) -> CGPoint {
        CGPoint(x: min(1, max(0, p.x / max(1, size.width))), y: min(1, max(0, p.y / max(1, size.height))))
    }
    private func rect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }
    private func previewPath(_ pts: [CGPoint], tool: EditTool) -> Path {
        guard let first = pts.first, let last = pts.last else { return Path() }
        let r = rect(first, last)
        if tool == .rectangle || tool == .redact { return Path(r) }
        if tool == .ellipse { return Path(ellipseIn: r) }
        var path = Path()
        path.move(to: first)
        if tool == .pen || tool == .highlight { for p in pts.dropFirst() { path.addLine(to: p) } }
        else {
            path.addLine(to: last)
            if tool == .arrow {
                let angle = atan2(last.y - first.y, last.x - first.x)
                for delta in [-0.5, 0.5] {
                    path.move(to: last)
                    path.addLine(to: CGPoint(x: last.x - 14 * cos(angle + delta), y: last.y - 14 * sin(angle + delta)))
                }
            }
        }
        return path
    }
    private func undoEdit() {
        guard let previous = undo.popLast() else { return }
        redo.append(snapshot); restore(previous); notice = "Undone."
    }
    private func redoEdit() {
        guard let next = redo.popLast() else { return }
        undo.append(snapshot); restore(next); notice = "Redone."
    }
    private func commit(_ next: CGImage) {
        remember()
        image = next; layers = []; selectedLayer = nil
        notice = "Image edited."
    }

    private func applyCrop() {
        guard let r = cropRect, r.width > 0.002, r.height > 0.002 else { return }
        let pixels = CGRect(x: r.minX * CGFloat(image.width), y: r.minY * CGFloat(image.height),
                            width: r.width * CGFloat(image.width), height: r.height * CGFloat(image.height)).integral
        if let cropped = flattened().cropping(to: pixels) { commit(cropped) }
        cropRect = nil
    }
    private func render(_ normalized: [CGPoint], on source: CGImage) {
        let w = source.width, h = source.height
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        ctx.draw(source, in: CGRect(x: 0, y: 0, width: w, height: h))
        if tool == .redact, let first = normalized.first, let last = normalized.last {
            let r = rect(first, last)
            let region = CGRect(x: r.minX * CGFloat(w), y: (1 - r.maxY) * CGFloat(h),
                                width: r.width * CGFloat(w), height: r.height * CGFloat(h)).integral
                .intersection(CGRect(x: 0, y: 0, width: w, height: h))
            guard !region.isEmpty else { return }
            let input = CIImage(cgImage: source)
            let blurred = input.clampedToExtent().applyingFilter("CIGaussianBlur",
                parameters: [kCIInputRadiusKey: max(18, CGFloat(w) * 0.025)])
            guard let patch = CIContext().createCGImage(blurred, from: region) else { return }
            ctx.draw(patch, in: region)
            if let result = ctx.makeImage() { commit(result) }
            return
        }
        ctx.translateBy(x: 0, y: CGFloat(h)); ctx.scaleBy(x: 1, y: -1)
        let pts = normalized.map { CGPoint(x: $0.x * CGFloat(w), y: $0.y * CGFloat(h)) }
        let line = max(1, thickness * CGFloat(w) / 800)
        if tool == .text, let p = pts.first {
            let font = CTFontCreateWithName("HelveticaNeue-Bold" as CFString, CGFloat(textSize), nil)
            let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: colorNS]
            let lineText = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
            ctx.translateBy(x: p.x, y: p.y + CTFontGetAscent(font)); ctx.scaleBy(x: 1, y: -1)
            ctx.textMatrix = .identity
            CTLineDraw(lineText, ctx)
        } else {
            let path = previewPath(pts, tool: tool).cgPath
            if tool == .redact { ctx.setFillColor(NSColor.black.cgColor); ctx.addPath(path); ctx.fillPath() }
            else {
                ctx.setStrokeColor(colorNS.withAlphaComponent(tool == .highlight ? 0.35 : 1).cgColor)
                ctx.setLineWidth(tool == .highlight ? line * 3 : line)
                ctx.setLineCap(.round); ctx.setLineJoin(.round)
                ctx.addPath(path); ctx.strokePath()
            }
        }
        if let result = ctx.makeImage() { commit(result) }
    }
    private func copy() {
        let board = NSPasteboard.general
        board.clearContents()
        if let layer = layers.first(where: { $0.id == selectedLayer }) {
            if let text = layer.text { board.setString(text, forType: .string) }
            else { board.writeObjects([NSImage(cgImage: layer.image, size: .zero)]) }
        } else { board.writeObjects([output]) }
        notice = "Copied to clipboard."
    }
    private func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "Screenshot.png"
        guard panel.runModal() == .OK, let url = panel.url,
              let data = NSBitmapImageRep(cgImage: flattened()).representation(using: .png, properties: [:]) else { return }
        do { try data.write(to: url, options: .atomic); notice = "Saved." }
        catch { notice = error.localizedDescription }
    }
}
