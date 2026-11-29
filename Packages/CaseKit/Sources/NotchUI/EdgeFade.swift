import SwiftUI

/// A scrolling answer fades out where it has more text past an edge, so no line is cut in half there. An answer
/// that fits shows whole, with no fade.
struct EdgeFade: ViewModifier {
    /// Which edges have more text past them.
    struct Edges: Equatable {
        var top = false
        var bottom = false

        init(top: Bool = false, bottom: Bool = false) {
            self.top = top
            self.bottom = bottom
        }

        /// More than a point of text past an edge counts; less is just rounding.
        init(_ scroll: ScrollGeometry) {
            top = scroll.contentOffset.y > 1
            bottom = scroll.contentOffset.y + scroll.containerSize.height < scroll.contentSize.height - 1
        }
    }

    var edges: Edges
    /// About a line: enough to soften the cut, not so much that it hides what's next to read.
    static let height: CGFloat = 24

    func body(content: Content) -> some View {
        content.mask {
            VStack(spacing: 0) {
                Self.fade(edges.top, toward: .top)
                Rectangle()
                Self.fade(edges.bottom, toward: .bottom)
            }
        }
    }

    /// Clear for the outer few points, where a cut line's sliver would still show, then easing in to full.
    private static func fade(_ isOn: Bool, toward edge: VerticalEdge) -> some View {
        let stops: [Gradient.Stop] = isOn
            ? [.init(color: .clear, location: 0), .init(color: .clear, location: 0.2), .init(color: .black, location: 1)]
            : [.init(color: .black, location: 0), .init(color: .black, location: 1)]
        return LinearGradient(stops: stops, startPoint: edge == .top ? .top : .bottom, endPoint: edge == .top ? .bottom : .top)
            .frame(height: height)
    }
}

extension View {
    func edgeFade(_ edges: EdgeFade.Edges) -> some View {
        modifier(EdgeFade(edges: edges))
    }
}
