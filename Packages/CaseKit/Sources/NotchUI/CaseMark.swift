import SwiftUI

/// The Case mark: a heavy round-capped C open to the right, one 45° cut at its lower left,
/// and the safelight dot in its mouth. Same grid as the brand SVG and `App/AppIcon.icon`:
/// ring radius 18, stroke 14, cut 4.5, dot radius 5.5 at 16.5 right of centre.
/// Below 16pt the cut is dropped, as the brand system asks.
public struct CaseMark: View {
    var ink: Color
    var dot: Color

    public init(ink: Color? = nil, dot: Color? = nil) {
        self.ink = ink ?? Theme.ink
        self.dot = dot ?? Theme.accent
    }

    public var body: some View {
        Canvas { context, size in
            Self.draw(in: &context, size: size, ink: ink, dot: dot)
        }
        .aspectRatio(1, contentMode: .fit)
    }

    /// The mark is 50 units tall and 47 wide (ring's left edge to the dot's right edge), centred in the box.
    static func draw(in context: inout GraphicsContext, size: CGSize, ink: Color, dot: Color) {
        let unit = min(size.width, size.height) / 50
        let center = CGPoint(x: size.width / 2 + 1.5 * unit, y: size.height / 2)

        var ring = Path()
        ring.addArc(center: center, radius: 18 * unit, startAngle: .degrees(45), endAngle: .degrees(315), clockwise: false)
        context.stroke(ring, with: .color(ink), style: StrokeStyle(lineWidth: 14 * unit, lineCap: .round))

        if min(size.width, size.height) >= 16 {
            var cut = context
            cut.blendMode = .clear
            cut.translateBy(x: center.x, y: center.y)
            cut.rotate(by: .degrees(135))
            cut.fill(Path(CGRect(x: 10 * unit, y: -2.25 * unit, width: 16 * unit, height: 4.5 * unit)), with: .color(.black))
        }

        let dotRadius = 5.5 * unit
        let dotCenter = CGPoint(x: center.x + 16.5 * unit, y: center.y)
        context.fill(Path(ellipseIn: CGRect(x: dotCenter.x - dotRadius, y: dotCenter.y - dotRadius, width: dotRadius * 2, height: dotRadius * 2)),
                     with: .color(dot))
    }
}

extension CaseMark {
    /// The mark as a template image for the menu bar, where macOS colours it to match.
    public static func menuBarImage() -> NSImage {
        let renderer = ImageRenderer(content: CaseMark(ink: .black, dot: .black).frame(width: 16, height: 16))
        renderer.scale = 2
        let image = renderer.nsImage ?? NSImage()
        image.isTemplate = true
        return image
    }
}
