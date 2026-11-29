@testable import Hands
import Testing

/// Which controls make the list when a window has more than fit.
struct ListingChoiceTests {
    @Test func everythingFitsInOrder() {
        #expect(Control.chosen(outOfView: [false, true, false], most: 10) == [0, 1, 2])
    }

    @Test func whatsShowingComesFirstWhenThereAreTooMany() {
        // A header (showing), rows scrolled away above (out of view), the rows on screen, more below.
        let page = [false, false, true, true, true, false, false, true]
        #expect(Control.chosen(outOfView: page, most: 4) == [0, 1, 5, 6], "only what's showing")
        #expect(Control.chosen(outOfView: page, most: 5) == [0, 1, 2, 5, 6], "then the first further away, in the window's order")
        #expect(Control.chosen(outOfView: [true, true, false], most: 1) == [2])
    }
}
