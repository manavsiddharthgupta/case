import CoreGraphics
@testable import NotchUI
import Testing

/// A long answer's fades grow with how far it's scrolled, instead of switching on at full strength.
struct EdgeFadeTests {
    // An answer 300 tall in 100 of room.
    private func edges(scrolledTo offset: CGFloat) -> EdgeFade.Edges {
        EdgeFade.Edges(offset: offset, content: 300, container: 100)
    }

    @Test func atTheTopOnlyTheBottomFades() {
        #expect(edges(scrolledTo: 0) == EdgeFade.Edges(top: 0, bottom: 1, scrolls: true))
    }

    @Test func aFewPointsDownTheTopBarelyFades() {
        #expect(edges(scrolledTo: 8).top == 0.25)
    }

    @Test func aFadesHeightDownTheTopFadesFully() {
        #expect(edges(scrolledTo: EdgeFade.height).top == 1)
        #expect(edges(scrolledTo: 150).top == 1)
    }

    @Test func nearTheEndTheBottomEasesOut() {
        #expect(edges(scrolledTo: 184).bottom == 0.5)
        #expect(edges(scrolledTo: 200).bottom == 0)
    }

    @Test func underAPointIsRounding() {
        #expect(edges(scrolledTo: 0.5).top == 0)
        #expect(edges(scrolledTo: 199.5).bottom == 0)
    }

    @Test func anAnswerThatFitsNeitherFadesNorScrolls() {
        #expect(EdgeFade.Edges(offset: 0, content: 80, container: 80) == EdgeFade.Edges())
    }
}
