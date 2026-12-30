import AppKit
import SwiftUI

enum BubblePreset: String, CaseIterable {
    case pulse = "Pulse", orbit = "Orbit", equalizer = "Equalizer", spark = "Spark", rings = "Rings"
    case cat = "Cat", document = "Document", robot = "Robot", custom = "Custom"
    static var samples: [Self] { [.cat, .document, .robot, .spark, .rings, .orbit] }

    @MainActor
    func draw(in rect: NSRect, phase: Double) {
        let colors: (NSColor, NSColor)
        switch self {
        case .pulse: colors = (.systemIndigo, .systemTeal)
        case .orbit: colors = (.systemPurple, .systemBlue)
        case .equalizer: colors = (.systemBlue, .systemCyan)
        case .spark: colors = (.systemPink, .systemPurple)
        case .rings: colors = (.systemTeal, .systemIndigo)
        case .cat: colors = (.systemOrange, .systemPink)
        case .document: colors = (.systemBlue, .systemIndigo)
        case .robot: colors = (.systemTeal, .systemIndigo)
        case .custom: colors = (.systemIndigo, .systemTeal)
        }
        let circle = NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
        NSGradient(starting: colors.0, ending: colors.1)?.draw(in: circle, angle: 35)
        let scale = min(rect.width, rect.height) / 56
        NSGraphicsContext.saveGraphicsState()
        let transform = NSAffineTransform()
        transform.translateX(by: rect.minX, yBy: rect.minY)
        transform.scale(by: scale)
        transform.concat()
        NSColor.white.setFill()
        NSColor.white.setStroke()
        switch self {
        case .cat, .document, .robot:
            let symbol = self == .cat ? "cat.fill" : self == .document ? "doc.text.fill" : "cpu.fill"
            let offset = 1.6 * sin(phase)
            if self == .robot {
                let head = NSBezierPath(roundedRect: NSRect(x: 13, y: 15 + offset, width: 30, height: 24), xRadius: 7, yRadius: 7)
                head.lineWidth = 2.5; head.stroke()
                for x in [21.0, 33.0] {
                    NSBezierPath(ovalIn: NSRect(x: x, y: 26 + offset, width: 4, height: 4)).fill()
                }
                let antenna = NSBezierPath()
                antenna.move(to: NSPoint(x: 28, y: 39 + offset)); antenna.line(to: NSPoint(x: 28, y: 44 + offset))
                antenna.lineWidth = 2; antenna.stroke()
                NSBezierPath(ovalIn: NSRect(x: 25, y: 42 + offset, width: 6, height: 6)).fill()
            } else if let icon = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 27, weight: .semibold)) {
                let tinted = NSImage(size: icon.size, flipped: false) { r in
                    icon.draw(in: r); NSColor.white.setFill(); r.fill(using: .sourceAtop); return true
                }
                tinted.draw(in: NSRect(x: 13, y: 13 + offset, width: 30, height: 30))
            }
        case .pulse, .equalizer, .custom:
            for i in 0..<5 {
                let h = 8 + 23 * abs(sin(phase + Double(i) * (self == .pulse ? 0.72 : 1.3)))
                NSBezierPath(roundedRect: NSRect(x: 12 + Double(i) * 7, y: (56 - h) / 2, width: 4, height: h), xRadius: 2, yRadius: 2).fill()
            }
        case .orbit:
            let orbit = NSBezierPath(ovalIn: NSRect(x: 12, y: 12, width: 32, height: 32))
            orbit.lineWidth = 1.5; orbit.stroke()
            NSBezierPath(ovalIn: NSRect(x: 23, y: 23, width: 10, height: 10)).fill()
            for i in 0..<2 {
                let a = phase + Double(i) * .pi
                NSBezierPath(ovalIn: NSRect(x: 25 + 16 * cos(a), y: 25 + 16 * sin(a), width: 6, height: 6)).fill()
            }
        case .spark:
            for (x, y, radius) in [(27.0, 28.0, 14.0), (41.0, 40.0, 5.0)] {
                let r = radius * (0.85 + 0.15 * sin(phase))
                let p = NSBezierPath()
                p.move(to: NSPoint(x: x, y: y + r))
                for j in 1...8 {
                    let a = Double(j) * .pi / 4 + .pi / 2
                    let d = j % 2 == 0 ? r : r * 0.28
                    p.line(to: NSPoint(x: x + cos(a) * d, y: y + sin(a) * d))
                }
                p.close(); p.fill()
            }
        case .rings:
            for i in 0..<3 {
                let r = 5 + Double(i) * 5 + 2 * sin(phase)
                let p = NSBezierPath(ovalIn: NSRect(x: 28-r, y: 28-r, width: r*2, height: r*2))
                p.lineWidth = 2; p.stroke()
            }
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

struct BubblePresetPicker: View {
    @ObservedObject var environment: AppEnvironment
    var onSelect: (() -> Void)?
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 78), spacing: 10)], spacing: 10) {
            ForEach(BubblePreset.samples, id: \.self) { preset in
                Button {
                    environment.setBubblePreset(preset)
                    onSelect?()
                } label: {
                    VStack(spacing: 5) {
                        TimelineView(.animation(minimumInterval: 1/24)) { timeline in
                            let phase = environment.bubbleAnimated ? timeline.date.timeIntervalSinceReferenceDate * 3 : 0
                            Image(nsImage: NSImage(size: NSSize(width: 56, height: 56), flipped: false) { rect in
                                preset.draw(in: rect, phase: phase); return true
                            }).resizable().frame(width: 42, height: 42)
                        }
                        Text(preset.rawValue).font(.caption.weight(.semibold))
                    }
                    .frame(maxWidth: .infinity).padding(8)
                    .background(environment.bubblePreset == preset ? Color.indigo.opacity(0.18) : Color.secondary.opacity(0.07),
                                in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(environment.bubblePreset == preset ? Color.indigo : .clear, lineWidth: 2))
                }.buttonStyle(.plain).pointerCursor()
            }
        }
    }
}
