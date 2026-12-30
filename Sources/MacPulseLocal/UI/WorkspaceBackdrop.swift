import SwiftUI

struct WorkspaceBackdrop: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        if scheme == .dark {
            Color(nsColor: .windowBackgroundColor).ignoresSafeArea()
        } else {
        GeometryReader { geo in
            ZStack(alignment: .topTrailing) {
                LinearGradient(colors: [Color(red: 0.91, green: 0.90, blue: 0.99),
                                        Color(red: 0.96, green: 0.94, blue: 0.99),
                                        Color(red: 0.92, green: 0.95, blue: 1)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                RibbonShape().fill(LinearGradient(colors: [.purple.opacity(0.16), .indigo.opacity(0.22), .blue.opacity(0.10)],
                                                  startPoint: .leading, endPoint: .trailing))
                    .frame(width: geo.size.width * 0.78, height: 155)
                RibbonShape().fill(.blue.opacity(0.08))
                    .frame(width: geo.size.width * 0.64, height: 105).offset(x: 24, y: 36)
                VStack {
                    Spacer()
                    HStack {
                        RibbonShape().fill(.purple.opacity(0.07))
                            .frame(width: geo.size.width * 0.55, height: 80).rotationEffect(.degrees(180))
                        Spacer()
                    }
                }
            }
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        }
    }
}

struct RibbonShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: 0, y: r.height))
        p.addCurve(to: CGPoint(x: r.width * 0.66, y: r.height * 0.10),
                   control1: CGPoint(x: r.width * 0.32, y: r.height),
                   control2: CGPoint(x: r.width * 0.52, y: -r.height * 0.18))
        p.addQuadCurve(to: CGPoint(x: r.width, y: r.height * 0.75),
                       control: CGPoint(x: r.width * 0.81, y: r.height * 0.07))
        p.addLine(to: CGPoint(x: r.width, y: r.height))
        p.closeSubpath()
        return p
    }
}
