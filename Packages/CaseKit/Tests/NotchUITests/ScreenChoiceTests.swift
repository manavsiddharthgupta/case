import CoreGraphics
@testable import NotchUI
import Testing

struct ScreenChoiceTests {
    let screens = [CGRect(x: 0, y: 0, width: 1512, height: 982), CGRect(x: 1512, y: 200, width: 2560, height: 1440)]

    @Test func picksTheScreenUnderThePointer() {
        #expect(ScreenChoice.index(under: CGPoint(x: 700, y: 500), in: screens) == 0)
        #expect(ScreenChoice.index(under: CGPoint(x: 2600, y: 900), in: screens) == 1)
    }

    @Test func thePointerAtTheTopOfAScreenCounts() {
        #expect(ScreenChoice.index(under: CGPoint(x: 2600, y: 1640), in: screens) == 1)
    }

    @Test func aPointerOffEveryScreenGoesToTheNearest() {
        #expect(ScreenChoice.index(under: CGPoint(x: 1000, y: 1500), in: screens) == 1)
        #expect(ScreenChoice.index(under: CGPoint(x: -40, y: 300), in: screens) == 0)
    }

    @Test func theBorderBelongsToTheScreenThePointerIsOn() {
        let laptop = screens[0]
        let right = CGRect(x: 1512, y: 0, width: 2560, height: 1440)
        let left = CGRect(x: -2560, y: 0, width: 2560, height: 1440)
        let above = CGRect(x: 0, y: 982, width: 2560, height: 1440)
        let below = CGRect(x: 0, y: -1440, width: 2560, height: 1440)
        for (point, other, onLaptop) in [(CGPoint(x: 1512, y: 500), right, false), (CGPoint(x: 0, y: 500), left, true),
                                         (CGPoint(x: 500, y: 982), above, true), (CGPoint(x: 500, y: 0), below, false)] {
            #expect(ScreenChoice.index(under: point, in: [laptop, other]) == (onLaptop ? 0 : 1))
            #expect(ScreenChoice.index(under: point, in: [other, laptop]) == (onLaptop ? 1 : 0))
        }
    }

    @Test func theOuterEdgesStillCount() {
        #expect(ScreenChoice.index(under: CGPoint(x: 700, y: 0), in: screens) == 0)
        #expect(ScreenChoice.index(under: CGPoint(x: 4072, y: 900), in: screens) == 1)
    }

    @Test func noScreensNoChoice() {
        #expect(ScreenChoice.index(under: .zero, in: []) == nil)
    }
}
