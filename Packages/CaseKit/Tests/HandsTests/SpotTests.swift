import AppKit
@testable import Hands
import Testing

/// Turning a spot in a picture into a spot on the screen, and choosing between a press and the pointer.
struct SpotTests {
    /// A picture of a window at (100, 50), 1000×600 points, shrunk to half.
    private let shot = Control.Shot(app: 1, window: AXUIElementCreateApplication(1), windowFrame: CGRect(x: 100, y: 50, width: 1000, height: 600),
                                    area: CGRect(x: 100, y: 30, width: 1000, height: 620), scale: 0.5, size: CGSize(width: 500, height: 310))

    @Test func aSpotInThePictureIsFoundOnTheScreen() throws {
        let point = try Control.screenPoint(of: CGPoint(x: 250, y: 100), in: shot, windowFrameNow: shot.windowFrame)
        #expect(point == CGPoint(x: 600, y: 230))
        let corner = try Control.screenPoint(of: .zero, in: shot, windowFrameNow: shot.windowFrame)
        #expect(corner == CGPoint(x: 100, y: 30), "the picture's corner is its area's, toolbar included")
    }

    @Test(arguments: [CGPoint(x: -1, y: 10), CGPoint(x: 500, y: 10), CGPoint(x: 10, y: 310), CGPoint(x: 10, y: -0.5)])
    func spotsOutsideThePictureAreRefused(_ spot: CGPoint) {
        #expect(throws: Control.SpotError.self) { try Control.screenPoint(of: spot, in: shot, windowFrameNow: shot.windowFrame) }
    }

    @Test func aWindowThatMovedSinceThePictureIsRefused() {
        let moved = shot.windowFrame.offsetBy(dx: 40, dy: 0)
        #expect(throws: Control.SpotError.self) { try Control.screenPoint(of: CGPoint(x: 10, y: 10), in: shot, windowFrameNow: moved) }
        let nudged = shot.windowFrame.offsetBy(dx: 1, dy: 0)
        #expect((try? Control.screenPoint(of: CGPoint(x: 10, y: 10), in: shot, windowFrameNow: nudged)) != nil, "rounding isn't moving")
    }

    private let window = CGRect(x: 0, y: 0, width: 1000, height: 800)

    @Test func aSmallControlAtTheSpotIsPressed() {
        #expect(Control.isPressable(.button, frame: CGRect(x: 10, y: 10, width: 80, height: 24), window: window, point: CGPoint(x: 50, y: 20)))
        #expect(Control.isPressable(.link, frame: CGRect(x: 10, y: 10, width: 200, height: 20), window: window, point: CGPoint(x: 15, y: 15)))
    }

    @Test func aBigControlIsClickedAtTheSpotInstead() {
        // A press acts at a control's middle, so a whole chat row or a canvas-sized button gets the real click.
        #expect(!Control.isPressable(.button, frame: CGRect(x: 0, y: 0, width: 600, height: 400), window: window, point: CGPoint(x: 10, y: 10)))
    }

    @Test(arguments: [Control.Kind.textField, .textBox, .slider, .date])
    func fieldsAndSlidersAreClickedWhereTheSpotIs(_ kind: Control.Kind) {
        #expect(!Control.isPressable(kind, frame: CGRect(x: 10, y: 10, width: 80, height: 24), window: window, point: CGPoint(x: 50, y: 20)))
    }

    @Test func aControlBesideTheSpotIsntPressed() {
        #expect(!Control.isPressable(.button, frame: CGRect(x: 10, y: 10, width: 80, height: 24), window: window, point: CGPoint(x: 200, y: 20)))
    }

    @Test func aSpotGoesToTheAppInTheLatestPicture() throws {
        // Finder always runs, and nothing here touches it.
        let finder = try #require(NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first).processIdentifier
        Control.remember(Control.Shot(app: finder, window: AXUIElementCreateApplication(finder), windowFrame: .zero, area: .zero, scale: 1, size: .zero))
        #expect(Control.appOfPicture()?.processIdentifier == finder)
        Control.forgetPicture()
        #expect(Control.appOfPicture() == nil, "after an action, no picture counts")
    }
}

/// Turning the scroll wheel at a spot: how far, and which way.
struct WheelTests {
    @Test func aScreenfulIsMostOfTheWindowAndTheEndIsTenOfThem() {
        let window = CGRect(x: 0, y: 0, width: 800, height: 500)
        #expect(Control.wheelDistance(.down, window: window) == 400)
        #expect(Control.wheelDistance(.top, window: window) == 4000)
    }

    @Test func theWheelTurnsInTenEvenSteps() {
        let down = Control.wheelTurns(.down, by: 400)
        #expect(down.count == 10 && down.allSatisfy { $0 == -40 }, "down is negative")
        #expect(Control.wheelTurns(.up, by: 400).allSatisfy { $0 == 40 })
        #expect(Control.wheelTurns(.top, by: 4000).reduce(0, +) == 4000)
    }
}
