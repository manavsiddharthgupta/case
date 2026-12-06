import CoreGraphics
@testable import NotchUI
import Testing

struct ScreenChoiceTests {
    /// A laptop at the origin, and a bigger monitor to its right and a little higher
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

    @Test func noScreensNoChoice() {
        #expect(ScreenChoice.index(under: .zero, in: []) == nil)
    }
}
