import SwiftUI

struct PremiumButtonStyle: ButtonStyle {
    var prominent = false
    func makeBody(configuration: Configuration) -> some View {
        PremiumButtonBody(configuration: configuration, prominent: prominent)
    }
}

private struct PremiumButtonBody: View {
    let configuration: ButtonStyle.Configuration
    let prominent: Bool
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false
    private var destructive: Bool { configuration.role == .destructive }
    private var tint: Color { destructive ? .red : .indigo }
    var body: some View {
        configuration.label
            .font(.system(.subheadline, design: .rounded).weight(.semibold))
            .padding(.horizontal, 15).padding(.vertical, 9)
            .foregroundStyle(prominent ? Color.white : (destructive ? Color.red : Color.primary))
            .background {
                RoundedRectangle(cornerRadius: 10).fill(
                    LinearGradient(colors: prominent ? [tint.opacity(0.76), tint] :
                        [Color(nsColor: .controlBackgroundColor), tint.opacity(scheme == .dark ? 0.22 : 0.08)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(tint.opacity(prominent ? 0.28 : 0.18)))
            .shadow(color: tint.opacity(enabled && hovering ? 0.25 : 0.10), radius: hovering ? 5 : 2, y: configuration.isPressed ? 0 : 2)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(enabled ? 1 : 0.48)
            .contentShape(RoundedRectangle(cornerRadius: 10))
            .pointerCursor()
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.14), value: hovering)
            .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
    }
}

struct ActionConfirmationSheet: View {
    let title: String
    let detail: String
    let actionTitle: String
    var icon = "trash"
    let cancel: () -> Void
    let action: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: icon).font(.system(size: 25, weight: .semibold))
                .foregroundStyle(.white).frame(width: 50, height: 50)
                .background(LinearGradient(colors: [.orange, .red], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 15))
            Text(title).font(.system(.title2, design: .rounded).bold())
            Text(detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel", action: cancel).buttonStyle(PremiumButtonStyle())
                    .keyboardShortcut(.cancelAction)
                Button(role: .destructive, action: action) { Text(actionTitle) }
                    .buttonStyle(PremiumButtonStyle(prominent: true))
            }
        }.padding(24).frame(width: 420)
    }
}

struct SurfaceButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        SurfaceButtonBody(configuration: configuration)
    }
}

private struct SurfaceButtonBody: View {
    let configuration: ButtonStyle.Configuration
    @State private var hover = false
    func feedback(_ active: Bool) -> Color { .indigo.opacity(active ? 0.12 : 0) }
    var body: some View {
        configuration.label
            .background(feedback(hover), in: RoundedRectangle(cornerRadius: 15))
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .pointerCursor()
            .onHover { hover = $0 }
            .animation(.easeOut(duration: 0.14), value: hover)
            .animation(.easeOut(duration: 0.10), value: configuration.isPressed)
    }
}

struct SelectionSwitch: View {
    let selected: Bool
    var body: some View {
        Toggle("Selected", isOn: .constant(selected))
            .labelsHidden().toggleStyle(.switch)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct WorkspaceSectionHeader: View {
    let title: String
    let subtitle: String
    let icon: String
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 24, weight: .semibold))
                .foregroundStyle(.white).frame(width: 48, height: 48)
                .background(LinearGradient(colors: [.purple, .indigo, .blue], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 15))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(.title2, design: .rounded).bold())
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }
}

struct GlassCard: ViewModifier {
    var tint: Color = .indigo
    var active = false
    @Environment(\.colorScheme) private var scheme
    @State private var hover = false
    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: 20)
                    .fill(.regularMaterial)
                    .overlay {
                        RoundedRectangle(cornerRadius: 20).fill(
                            LinearGradient(colors: [tint.opacity(scheme == .dark ? 0.22 : 0.13), .clear],
                                           startPoint: .topLeading, endPoint: .bottomTrailing))
                    }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 20)
                    .strokeBorder(tint.opacity(active || hover ? 0.65 : 0.18), lineWidth: active ? 2 : 1)
                    .allowsHitTesting(false)
            }
            .shadow(color: tint.opacity(active ? 0.30 : hover ? 0.22 : 0.04), radius: active || hover ? 12 : 3, y: 3)
            .onHover { hover = $0 }
            .animation(.easeOut(duration: 0.18), value: hover)
    }
}

struct WorkspaceMenu<Value: Hashable>: View {
    let title: String
    @Binding var selection: Value
    let options: [Value]
    var display: (Value) -> String = { String(describing: $0) }
    @State private var open = false
    @State private var hover = false

    var body: some View {
        Button { open.toggle() } label: {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    Text(display(selection)).font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: open ? "chevron.up" : "chevron.down")
                    .font(.caption.weight(.bold)).foregroundStyle(.indigo)
                    .padding(7).background(.indigo.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(minWidth: 120, alignment: .leading)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11)
                .strokeBorder(Color.indigo.opacity(open || hover ? 0.9 : 0.48), lineWidth: open || hover ? 2 : 1.3))
            .contentShape(RoundedRectangle(cornerRadius: 11))
        }
        .buttonStyle(.plain).pointerCursor()
        .onHover { hover = $0 }
        .popover(isPresented: $open, arrowEdge: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(options, id: \.self) { option in
                        Button { selection = option; open = false } label: {
                            HStack {
                                Text(display(option)).lineLimit(2)
                                Spacer(minLength: 12)
                                if option == selection { Image(systemName: "checkmark.circle.fill").foregroundStyle(.indigo) }
                            }
                            .font(.subheadline.weight(option == selection ? .semibold : .regular))
                            .padding(9).frame(maxWidth: .infinity, alignment: .leading)
                            .background(option == selection ? Color.indigo.opacity(0.13) : .clear, in: RoundedRectangle(cornerRadius: 8))
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain).pointerCursor()
                    }
                }.padding(8)
            }.frame(minWidth: 190, idealWidth: 240, maxWidth: 320, maxHeight: 320)
        }
        .accessibilityLabel(title + ": " + display(selection))
    }
}

struct SettingsCard<Content: View>: View {
    let title: String
    let icon: String
    @ViewBuilder var content: Content
    init(_ title: String, icon: String, @ViewBuilder content: () -> Content) {
        self.title = title; self.icon = icon; self.content = content()
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon).font(.system(.title3, design: .rounded).bold())
                .foregroundStyle(.indigo)
            Divider()
            content
        }.padding(16).frame(maxWidth: .infinity, alignment: .leading).modifier(GlassCard())
    }
}

struct WorkspaceInputStyle: ViewModifier {
    @Environment(\.isEnabled) private var enabled
    @State private var hover = false
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 11).padding(.vertical, 8)
            .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.indigo.opacity(hover ? 0.65 : 0.38), lineWidth: hover ? 1.6 : 1.2))
            .opacity(enabled ? 1 : 0.6)
            .onHover { hover = $0 }
    }
}
extension View {
    func workspaceInput() -> some View { modifier(WorkspaceInputStyle()) }
}

struct PointerCursor: ViewModifier {
    @Environment(\.isEnabled) private var enabled
    @State private var pointing = false
    func body(content: Content) -> some View {
        content.onHover { inside in
            if inside && enabled { NSCursor.pointingHand.set(); pointing = true }
            else if pointing { NSCursor.arrow.set(); pointing = false }
        }.onDisappear {
            if pointing { NSCursor.arrow.set(); pointing = false }
        }
    }
}
extension View {
    func pointerCursor() -> some View { modifier(PointerCursor()) }
}

struct MasonryLayout: Layout {
    let columns: Int
    var spacing: CGFloat = 12
    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (CGFloat, [CGPoint], CGFloat) {
        let count = max(1, columns)
        let cell = max(0, (width - CGFloat(count - 1) * spacing) / CGFloat(count))
        var heights = Array(repeating: CGFloat.zero, count: count)
        var positions: [CGPoint] = []
        for view in subviews {
            let column = heights.indices.min(by: { heights[$0] < heights[$1] }) ?? 0
            positions.append(CGPoint(x: CGFloat(column) * (cell + spacing), y: heights[column]))
            heights[column] += view.sizeThatFits(ProposedViewSize(width: cell, height: nil)).height + spacing
        }
        return (cell, positions, max(0, (heights.max() ?? 0) - spacing))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 700
        return CGSize(width: width, height: arrange(width, subviews).2)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let (cell, positions, _) = arrange(bounds.width, subviews)
        for (view, point) in zip(subviews, positions) {
            view.place(at: CGPoint(x: bounds.minX + point.x, y: bounds.minY + point.y),
                       anchor: .topLeading, proposal: ProposedViewSize(width: cell, height: nil))
        }
    }
}
