import SwiftUI

struct EdgeFade: ViewModifier {
    struct Edges: Equatable {
        var top: CGFloat = 0
        var bottom: CGFloat = 0
        var scrolls = false

        init(top: CGFloat = 0, bottom: CGFloat = 0, scrolls: Bool = false) {
            self.top = top
            self.bottom = bottom
            self.scrolls = scrolls
        }

        init(_ scroll: ScrollGeometry) {
            self.init(offset: scroll.contentOffset.y, content: scroll.contentSize.height, container: scroll.containerSize.height)
        }

        init(offset: CGFloat, content: CGFloat, container: CGFloat) {
            top = Self.strength(offset)
            bottom = Self.strength(content - offset - container)
            scrolls = content > container + 1
        }

        private static func strength(_ past: CGFloat) -> CGFloat {
            past > 1 ? min(past / EdgeFade.height, 1) : 0
        }
    }

    var edges: Edges
    var length: CGFloat = EdgeFade.height
    static let height: CGFloat = 32
    static let inset: CGFloat = 10

    func body(content: Content) -> some View {
        content.mask {
            VStack(spacing: 0) {
                if length == Self.height {
                    Self.fade(edges.top, toward: .top)
                    Rectangle()
                    Self.fade(edges.bottom, toward: .bottom)
                } else {
                    Self.long(edges.top, toward: .top, length: length)
                    Rectangle()
                    Self.long(edges.bottom, toward: .bottom, length: length)
                }
            }
        }
    }

    private static func fade(_ strength: CGFloat, toward edge: VerticalEdge) -> some View {
        let shown = { (full: CGFloat) in Color.black.opacity(1 - strength * (1 - full)) }
        let stops: [Gradient.Stop] = [.init(color: shown(0), location: 0), .init(color: shown(0), location: 0.25),
                                      .init(color: shown(0.3), location: 0.55), .init(color: shown(0.8), location: 0.8),
                                      .init(color: shown(1), location: 1)]
        return LinearGradient(stops: stops, startPoint: edge == .top ? .top : .bottom, endPoint: edge == .top ? .bottom : .top)
            .frame(height: height)
    }

    private static func long(_ strength: CGFloat, toward edge: VerticalEdge, length: CGFloat) -> some View {
        let samples = 12
        let stops = (0 ... samples).map { step -> Gradient.Stop in
            let at = CGFloat(step) / CGFloat(samples)
            let x = max(0, (at - 0.08) / 0.92)
            let shown = x * x * (3 - 2 * x)
            return .init(color: Color.black.opacity(1 - strength * (1 - shown)), location: at)
        }
        return LinearGradient(stops: stops, startPoint: edge == .top ? .top : .bottom, endPoint: edge == .top ? .bottom : .top)
            .frame(height: length)
    }
}

extension View {
    func edgeFade(_ edges: EdgeFade.Edges, length: CGFloat = EdgeFade.height) -> some View {
        modifier(EdgeFade(edges: edges, length: length))
    }
}
