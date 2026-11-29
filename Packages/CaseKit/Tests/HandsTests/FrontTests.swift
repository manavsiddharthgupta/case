@testable import Hands
import Testing

/// When a task ends, whether Case takes the user back to the app they were in.
struct FrontTests {
    let trip = Control.Trip(from: 10, brought: [20, 30])

    @Test func takesTheUserBackFromAnAppCaseBroughtForward() {
        #expect(Control.shouldSwitchBack(trip, front: 20))
        #expect(Control.shouldSwitchBack(trip, front: 30))
    }

    @Test func leavesTheUserWhereTheyMovedThemselves() {
        // They went to another app, or are already back.
        #expect(!Control.shouldSwitchBack(trip, front: 40))
        #expect(!Control.shouldSwitchBack(trip, front: 10))
        // They clicked in the app Case brought forward: it's theirs now.
        var clicked = trip
        clicked.userClicked = true
        #expect(!Control.shouldSwitchBack(clicked, front: 20))
    }

    @Test func hasNowhereToGoWhenTheUserWasInCase() {
        #expect(!Control.shouldSwitchBack(Control.Trip(from: nil, brought: [20]), front: 20))
        #expect(!Control.shouldSwitchBack(trip, front: nil))
    }
}
