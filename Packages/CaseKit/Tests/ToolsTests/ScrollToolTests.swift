@testable import Hands
@testable import Tools
import Testing

struct ScrollToolTests {
    @Test func aScreenfulKeepsALineOrTwoInView() {
        // 300 points showing of 1,200: a screenful is 0.9 × 300 of the 900 that can scroll.
        #expect(abs(Control.barPosition(from: 0, .down, shown: 300, whole: 1_200) - 0.3) < 0.0001)
        #expect(abs(Control.barPosition(from: 0.5, .up, shown: 300, whole: 1_200) - 0.2) < 0.0001)
    }

    @Test func itNeverGoesPastTheEnds() {
        #expect(Control.barPosition(from: 0.9, .down, shown: 300, whole: 1_200) == 1)
        #expect(Control.barPosition(from: 0.1, .up, shown: 300, whole: 1_200) == 0)
        #expect(Control.barPosition(from: 0.4, .top, shown: 300, whole: 1_200) == 0)
        #expect(Control.barPosition(from: 0.4, .bottom, shown: 300, whole: 1_200) == 1)
        #expect(Control.barPosition(from: 0, .down, shown: 300, whole: 300) == 1, "everything already shows")
    }

    @Test func webPagesUseTheKeysAPersonWould() {
        #expect(Control.ScrollDirection.allCases.map(\.key) == ["pageup", "pagedown", "home", "end"])
        #expect(Control.ScrollDirection.allCases.allSatisfy { KeyCombo($0.key) != nil })
    }

    @Test func claudeHearsWhereItIs() {
        #expect(ControlTools.describe(.moved(position: 0.4), .down) == "Scrolled down. It's now 40% of the way down.")
        #expect(ControlTools.describe(.moved(position: 1), .bottom).hasPrefix("Scrolled to the bottom. It's at the bottom now."))
        #expect(ControlTools.describe(.moved(position: 0), .up).hasPrefix("Scrolled up. It's at the top now."))
        #expect(ControlTools.describe(.moved(position: nil), .down) == "Scrolled down.")
        #expect(ControlTools.describe(.stayed, .bottom).hasPrefix("Nothing moved: it's already at the bottom"))
        #expect(ControlTools.describe(.stayed, .up).hasPrefix("Nothing moved: it's already at the top"))
    }
}

/// Scrolling at a spot, as Claude reads it.
struct SpotScrollToolTests {
    @Test func theWheelSaysThePictureShowsWhetherItMoved() {
        #expect(ControlTools.describe(.wheeled, .up).hasPrefix("Turned the scroll wheel up there."))
        #expect(ControlTools.describe(.wheeled, .bottom).contains("far toward the bottom"))
    }

    @Test func aNumberAndASpotTogetherAreRefused() async {
        let scroll = Toolbox.tools(notes: nil, reminders: nil) { _ in false }.first { $0.name == "scroll" }!
        let result = await scroll.run(["direction": "down", "number": 2, "x": 10, "y": 10])
        #expect(result.isError && result.text.contains("either"))
        let half = await scroll.run(["direction": "down", "y": 10])
        #expect(half.isError)
    }
}
