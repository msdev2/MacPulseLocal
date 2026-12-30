import SwiftUI
import AppKit

struct ScreenFinding: Decodable, Identifiable {
    let title: String?
    let issue: String?
    let solution: String?
    let x1: Double?
    let y1: Double?
    let x2: Double?
    let y2: Double?

    var id: String { "\(title ?? "")-\(x1 ?? 0)-\(y1 ?? 0)-\(x2 ?? 0)-\(y2 ?? 0)" }
    var bounds: CGRect? {
        guard let x1, let y1, let x2, let y2,
              x1.isFinite, y1.isFinite, x2.isFinite, y2.isFinite,
              x1 >= 0, y1 >= 0, x2 <= 1000, y2 <= 1000,
              x2 - x1 >= 8, y2 - y1 >= 8 else { return nil }
        return CGRect(x: x1 / 1000, y: y1 / 1000, width: (x2 - x1) / 1000, height: (y2 - y1) / 1000)
    }
    var heading: String { title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? title! : "Screen section" }
    var fix: String { solution?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? solution! : "No solution suggested." }
}

struct ScreenIssueMap: View {
    let image: NSImage
    let findings: [ScreenFinding]
    let solutions: Bool
    var selected: Int? = nil
    var onSelect: ((Int) -> Void)? = nil

    private var color: Color { solutions ? .green : .orange }
    private var aspect: CGFloat { max(0.01, image.size.width / max(1, image.size.height)) }

    private func callouts(in size: CGSize) -> [CGRect] {
        let width = min(210, max(70, size.width * 0.4))
        let height: CGFloat = 32
        var placed: [CGRect] = []
        for finding in findings {
            guard let box = finding.bounds else { placed.append(.null); continue }
            let r = CGRect(x: box.minX * size.width, y: box.minY * size.height,
                           width: box.width * size.width, height: box.height * size.height)
            func candidate(_ x: CGFloat, _ y: CGFloat) -> CGRect {
                CGRect(x: min(max(0, x), max(0, size.width - width)),
                       y: min(max(0, y), max(0, size.height - height)), width: width, height: height)
            }
            var options = [candidate(r.minX, r.minY - height - 3), candidate(r.minX, r.maxY + 3)]
            for row in 0..<max(1, Int(size.height / (height + 3))) {
                options.append(candidate(r.minX, CGFloat(row) * (height + 3)))
            }
            let chosen = options.first { option in
                !placed.contains { $0.insetBy(dx: -2, dy: -2).intersects(option) }
            } ?? options[0]
            placed.append(chosen)
        }
        return placed
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            GeometryReader { geo in
                let labels = callouts(in: geo.size)
                ZStack(alignment: .topLeading) {
                    Image(nsImage: image).resizable().interpolation(.high)
                        .frame(width: geo.size.width, height: geo.size.height)
                    ForEach(Array(findings.enumerated()), id: \.offset) { index, finding in
                        if let box = finding.bounds {
                            let r = CGRect(x: box.minX * geo.size.width, y: box.minY * geo.size.height,
                                           width: box.width * geo.size.width, height: box.height * geo.size.height)
                            Rectangle().fill(color.opacity(selected == index ? 0.18 : 0.07))
                                .overlay { Rectangle().strokeBorder(color, lineWidth: selected == index ? 3 : 2) }
                                .frame(width: r.width, height: r.height)
                                .position(x: r.midX, y: r.midY)
                                .onTapGesture { onSelect?(index) }
                            Text("\(index + 1)").font(.system(size: 11, weight: .bold, design: .rounded))
                                .foregroundStyle(.white).frame(width: 21, height: 21)
                                .background(color, in: Circle())
                                .overlay { Circle().strokeBorder(.white, lineWidth: 1) }
                                .position(x: min(max(11, r.minX + 10), max(11, geo.size.width - 11)),
                                          y: min(max(11, r.minY + 10), max(11, geo.size.height - 11)))
                                .onTapGesture { onSelect?(index) }
                        }
                    }
                    ForEach(Array(findings.enumerated()), id: \.offset) { index, finding in
                        if labels.indices.contains(index), !labels[index].isNull {
                            let r = labels[index]
                            HStack(spacing: 4) {
                                Text("\(index + 1)").font(.system(size: 10, weight: .bold))
                                Text(solutions ? finding.fix : (finding.issue ?? finding.heading))
                                    .font(.system(size: 10, weight: .semibold)).lineLimit(2)
                            }
                            .foregroundStyle(.white).padding(.horizontal, 5)
                            .frame(width: r.width, height: r.height, alignment: .leading)
                            .background(color.opacity(0.94), in: RoundedRectangle(cornerRadius: 5))
                            .position(x: r.midX, y: r.midY)
                            .onTapGesture { onSelect?(index) }
                        }
                    }
                }.clipped()
            }.aspectRatio(aspect, contentMode: .fit)
            VStack(alignment: .leading, spacing: 9) {
                Label(solutions ? "Suggested fixes" : "Located issues", systemImage: solutions ? "lightbulb" : "exclamationmark.triangle")
                    .font(.headline).foregroundStyle(color)
                ForEach(Array(findings.enumerated()), id: \.offset) { index, finding in
                    HStack(alignment: .top, spacing: 9) {
                        Text("\(index + 1)").font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundStyle(.white).frame(width: 22, height: 22).background(color, in: Circle())
                        VStack(alignment: .leading, spacing: 3) {
                            Text(finding.heading).font(.subheadline.weight(.semibold))
                            Text(solutions ? finding.fix : (finding.issue ?? "Visual issue"))
                                .font(.callout).foregroundStyle(.secondary)
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(8)
                    .background(selected == index ? color.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                    .onTapGesture { onSelect?(index) }
                }
            }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(color.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    @MainActor
    func renderedImage() -> NSImage? {
        let renderer = ImageRenderer(content: self
            .environment(\.colorScheme, .light)
            .padding(20).background(Color.white)
            .frame(width: 1400)
            .fixedSize(horizontal: false, vertical: true))
        renderer.scale = 1
        return renderer.nsImage
    }
}
