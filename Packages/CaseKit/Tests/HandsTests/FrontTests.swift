@testable import Hands
import Testing

struct FrontTests {
    let trip = Control.Trip(from: 10, brought: [20, 30])

    @Test func takesTheUserBackFromAnAppCaseBroughtForward() {
        #expect(Control.shouldSwitchBack(trip, front: 20))
        #expect(Control.shouldSwitchBack(trip, front: 30))
    }

    @Test func leavesTheUserWhereTheyMovedThemselves() {
        #expect(!Control.shouldSwitchBack(trip, front: 40))
        #expect(!Control.shouldSwitchBack(trip, front: 10))
        var clicked = trip
        clicked.userClicked = true
        #expect(!Control.shouldSwitchBack(clicked, front: 20))
    }

    @Test func hasNowhereToGoWhenTheUserWasInCase() {
        #expect(!Control.shouldSwitchBack(Control.Trip(from: nil, brought: [20]), front: 20))
        #expect(!Control.shouldSwitchBack(trip, front: nil))
    }
}
