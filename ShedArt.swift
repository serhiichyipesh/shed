import SwiftUI

/// The app icon, also used inside the app: a metal terminal whose screen shows a shed with a prompt in it.
/// Drawn on a 100 × 100 grid.
struct ShedArt: View {
    /// Things still standing in the shed, 0 to 6. Without any, the prompt is there.
    var blocks = 0
    var isLit = true
    /// How far the last block has dropped, 0 to 1.
    var drop = 1.0

    private static let amber = Color(red: 1, green: 0.70, blue: 0.28), hot = Color(red: 1, green: 0.92, blue: 0.74)

    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 100, y: size.height / 100)
            frame(&context)
            screen(&context)
        }
        .aspectRatio(1, contentMode: .fit).accessibilityHidden(true)
    }

    private func tile(_ inset: CGFloat, _ radius: CGFloat) -> Path {
        Path(roundedRect: CGRect(x: inset, y: inset, width: 100 - inset * 2, height: 100 - inset * 2), cornerRadius: radius, style: .continuous)
    }

    private func vertical(_ colors: [Color], _ from: CGFloat = 0, _ to: CGFloat = 100) -> GraphicsContext.Shading {
        .linearGradient(Gradient(colors: colors), startPoint: CGPoint(x: 50, y: from), endPoint: CGPoint(x: 50, y: to))
    }

    private func frame(_ context: inout GraphicsContext) {
        // Metal body: light from above, with a soft sheen running across it
        context.fill(tile(0, 22.5), with: vertical([Color(white: 0.47), Color(white: 0.27), Color(white: 0.17), Color(white: 0.11)]))
        context.fill(tile(0, 22.5), with: .linearGradient(Gradient(stops: [
            .init(color: .white.opacity(0), location: 0.12), .init(color: .white.opacity(0.20), location: 0.30), .init(color: .white.opacity(0), location: 0.46),
            .init(color: .white.opacity(0), location: 0.66), .init(color: .white.opacity(0.09), location: 0.80), .init(color: .white.opacity(0), location: 0.92),
        ]), startPoint: .zero, endPoint: CGPoint(x: 100, y: 100)))
        // Polished edge
        context.stroke(tile(0.5, 22), with: vertical([.white.opacity(0.75), .white.opacity(0.12), .black.opacity(0.35), .white.opacity(0.14)]), lineWidth: 0.9)
        // The step down to the glass
        context.stroke(tile(7.3, 16), with: vertical([.black.opacity(0.75), .black.opacity(0.35), .white.opacity(0.30)]), lineWidth: 1.5)
    }

    private func screen(_ context: inout GraphicsContext) {
        let glass = tile(8, 15.3)
        context.clip(to: glass)
        context.fill(glass, with: vertical([Color(red: 0.075, green: 0.085, blue: 0.105), Color(red: 0.03, green: 0.035, blue: 0.045)]))
        if isLit {
            context.fill(glass, with: .radialGradient(Gradient(colors: [Self.amber.opacity(0.26), Self.amber.opacity(0.06), .clear]), center: CGPoint(x: 50, y: 56), startRadius: 0, endRadius: 46))
        }

        // Glow first, then the sharp lines on top
        if isLit {
            for (blur, opacity) in [(5.0, 0.75), (1.6, 0.8)] {
                context.drawLayer { layer in
                    layer.addFilter(.blur(radius: blur)); layer.opacity = opacity
                    shed(&layer, .color(Self.amber))
                }
            }
        }
        shed(&context, isLit ? vertical([Self.hot, Self.amber], 22, 82) : .color(.white.opacity(0.20)))

        // Screen lines, a dark top edge, and a reflection
        for y in stride(from: 8.0, to: 92, by: 1.5) { context.fill(Path(CGRect(x: 8, y: y, width: 84, height: 0.5)), with: .color(.black.opacity(0.16))) }
        context.drawLayer { layer in
            layer.addFilter(.blur(radius: 1.8))
            layer.stroke(tile(7.5, 15.8), with: vertical([.black.opacity(0.95), .black.opacity(0.4), .clear]), lineWidth: 3.6)
        }
        context.fill(Path { path in
            path.move(to: CGPoint(x: 8, y: 8)); path.addLine(to: CGPoint(x: 74, y: 8))
            path.addQuadCurve(to: CGPoint(x: 8, y: 50), control: CGPoint(x: 44, y: 34)); path.closeSubpath()
        }, with: .linearGradient(Gradient(colors: [.white.opacity(0.17), .white.opacity(0.02)]), startPoint: CGPoint(x: 18, y: 8), endPoint: CGPoint(x: 38, y: 40)))
    }

    private func shed(_ context: inout GraphicsContext, _ paint: GraphicsContext.Shading) {
        func line(_ points: [(CGFloat, CGFloat)], _ width: CGFloat) {
            context.stroke(Path { $0.addLines(points.map { CGPoint(x: $0.0, y: $0.1) }) }, with: paint, style: StrokeStyle(lineWidth: width, lineCap: .round, lineJoin: .round))
        }
        line([(22, 49), (50, 25.5), (78, 49)], 5.4)
        line([(29.5, 53), (29.5, 75.5), (70.5, 75.5), (70.5, 53)], 4.2)
        if blocks == 0 {
            line([(40, 53), (47.5, 59.5), (40, 66)], 4.2)
            line([(52, 66), (60.5, 66)], 4.2)
        }
        let spots: [(CGFloat, CGFloat)] = [(35.5, 64), (45.6, 64), (55.7, 64), (35.5, 54.2), (45.6, 54.2), (45.6, 44.4)]
        for (index, spot) in spots.prefix(blocks).enumerated() {
            let (x, end) = spot, isLast = index == blocks - 1
            let y = isLast ? 38 + (end - 38) * drop * drop : end // Falls faster and faster.
            context.fill(Path(roundedRect: CGRect(x: x, y: y, width: 8.6, height: 8.2), cornerRadius: 1.3), with: paint)
        }
    }
}

/// The shed fills up block by block and gets cleared, over and over, while something loads.
struct LiveShed: View {
    let isWorking: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if isWorking, !reduceMotion {
            TimelineView(.animation(minimumInterval: 1 / 30)) { timeline in
                // Six drops, then the clean shed for as long as three.
                let beat = (timeline.date.timeIntervalSinceReferenceDate / 0.3).truncatingRemainder(dividingBy: 9)
                ShedArt(blocks: beat < 6 ? Int(beat) + 1 : 0, drop: min(beat.truncatingRemainder(dividingBy: 1) * 1.6, 1))
            }
        } else {
            ShedArt()
        }
    }
}

/// An empty list: the picture and a line of text.
struct EmptyShed: View {
    let title: String
    var text = "", isLit = true

    var body: some View {
        VStack(spacing: 6) {
            ShedArt(isLit: isLit).frame(width: 96).padding(.bottom, 6)
            Text(title).font(.title3.bold())
            if !text.isEmpty { Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center) }
        }
        .padding(20)
        // Fills the page, so the header above stays where it is.
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Writes the app icon for build.sh: 824 of 1024 points, like Apple's own icons.
@MainActor func writeIcon(to file: String) {
    let icon = ShedArt().frame(width: 824, height: 824)
        .shadow(color: .black.opacity(0.35), radius: 14, y: 11).frame(width: 1024, height: 1024)
    let renderer = ImageRenderer(content: icon)
    guard let image = renderer.cgImage, let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { fatalError("no icon") }
    try! data.write(to: URL(fileURLWithPath: file))
}
