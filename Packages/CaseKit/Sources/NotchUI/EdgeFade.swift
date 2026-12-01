import SwiftUI

/// A scrolling answer fades out where it has more text past an edge, so no line is cut in half there. An answer
/// that fits shows whole, with no fade.
struct EdgeFade: ViewModifier {
    /// How much each edge fades, from 0 to 1. It grows with the text scrolled past that edge, so the first
    /// points of a scroll barely touch the line at the edge instead of fading it at once.
    struct Edges: Equatable {
        var top: CGFloat = 0
        var bottom: CGFloat = 0
        /// The answer is taller than its room, so it gets `inset` of space above and below.
        var scrolls = false

        init(top: CGFloat = 0, bottom: CGFloat = 0, scrolls: Bool = false) {
            self.top = top
            self.bottom = bottom
            self.scrolls = scrolls
        }

        /// Full strength once a fade's height of text is past the edge. Under a point is just rounding.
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
    /// A little under two lines: enough to soften the cut, not so much that it hides what's next to read.
    static let height: CGFloat = 32
    /// Space above and below an answer that scrolls, so at either end its first and last lines sit clear of the
    /// edge, and scrolling moves this space under the fade before any text.
    static let inset: CGFloat = 10

    func body(content: Content) -> some View {
        content.mask {
            VStack(spacing: 0) {
                Self.fade(edges.top, toward: .top)
                Rectangle()
                Self.fade(edges.bottom, toward: .bottom)
            }
        }
    }

    /// Clear for the outer quarter, where a cut line's sliver would still show, then easing in slowly at first, so
    /// the bottom of a cut line doesn't show as a grey streak. A weaker fade only dims that far.
    private static func fade(_ strength: CGFloat, toward edge: VerticalEdge) -> some View {
        let shown = { (full: CGFloat) in Color.black.opacity(1 - strength * (1 - full)) }
        let stops: [Gradient.Stop] = [.init(color: shown(0), location: 0), .init(color: shown(0), location: 0.25),
                                      .init(color: shown(0.3), location: 0.55), .init(color: shown(0.8), location: 0.8),
                                      .init(color: shown(1), location: 1)]
        return LinearGradient(stops: stops, startPoint: edge == .top ? .top : .bottom, endPoint: edge == .top ? .bottom : .top)
            .frame(height: height)
    }
}

extension View {
    func edgeFade(_ edges: EdgeFade.Edges) -> some View {
        modifier(EdgeFade(edges: edges))
    }
}
