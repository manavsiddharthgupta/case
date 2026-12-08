import CoreGraphics
@testable import Hands
import Testing

struct WindowsTests {
    // A 1470×956 laptop screen under a 33-point menu bar, in Accessibility's top-left coordinates.
    private let area = CGRect(x: 0, y: 33, width: 1470, height: 923)
    private let now = CGSize(width: 800, height: 600)

    @Test func halvesSplitTheScreenWithNoGapOrOverlap() {
        let left = Windows.Place.left.frame(in: area, size: now), right = Windows.Place.right.frame(in: area, size: now)
        #expect(left == CGRect(x: 0, y: 33, width: 735, height: 923))
        #expect(right == CGRect(x: 735, y: 33, width: 735, height: 923))
    }

    @Test func thirdsAddUpToTheWholeWidth() {
        let thirds = [Windows.Place.leftThird, .middleThird, .rightThird].map { $0.frame(in: area, size: now) }
        #expect(thirds[0].maxX <= thirds[1].minX + 1 && thirds[1].maxX <= thirds[2].minX + 1)
        #expect(thirds[2].maxX == area.maxX)
        #expect(Windows.Place.rightTwoThirds.frame(in: area, size: now).minX == thirds[1].minX)
    }

    @Test func quartersStartBelowTheMenuBar() {
        #expect(Windows.Place.topRight.frame(in: area, size: now).origin == CGPoint(x: 735, y: 33))
        #expect(Windows.Place.bottomLeft.frame(in: area, size: now).maxY == area.maxY)
    }

    @Test func aSecondScreenAboveKeepsItsOwnOrigin() {
        let external = CGRect(x: -204, y: -1080 + 33, width: 1920, height: 1047)
        #expect(Windows.Place.left.frame(in: external, size: now) == CGRect(x: -204, y: -1047, width: 960, height: 1047))
    }

    @Test func centerKeepsTheSizeButNeverSpillsOver() {
        #expect(Windows.Place.center.frame(in: area, size: now) == CGRect(x: 335, y: 195, width: 800, height: 600))
        #expect(Windows.Place.center.frame(in: area, size: CGSize(width: 3000, height: 2000)) == area)
    }

    @Test func screensByNameOrByKind() {
        let laptop = Screens.Info(name: "Built-in Retina Display", isBuiltIn: true, frame: .zero, area: .zero)
        let monitor = Screens.Info(name: "D27-30", isBuiltIn: false, frame: .zero, area: .zero)
        #expect(Screens.pick("d27", from: [laptop, monitor])?.name == "D27-30")
        #expect(Screens.pick("external", from: [laptop, monitor])?.name == "D27-30")
        #expect(Screens.pick("my laptop", from: [monitor, laptop])?.name == "Built-in Retina Display")
        #expect(Screens.pick("projector", from: [laptop, monitor]) == nil)
    }

    @Test func saysWhenAWindowDidntFit() {
        let wanted = CGRect(x: 735, y: 33, width: 735, height: 923)
        #expect(Windows.describe("Chrome", .right, wanted: wanted, got: wanted, resizable: true) == "Chrome is on the right.")
        let wide = CGRect(x: 735, y: 33, width: 900, height: 923)
        #expect(Windows.describe("Herdr", .right, wanted: wanted, got: wide, resizable: true)
            == "Herdr is on the right. It won't get smaller than 900×923, so it overlaps whatever is next to it.")
        #expect(Windows.describe("Calculator", .right, wanted: wanted, got: CGRect(x: 735, y: 33, width: 230, height: 400), resizable: false)
            .contains("can't be resized"))
    }

    @Test func placesReadNaturally() {
        #expect(Windows.spoken(.topLeft) == "on the top left")
        #expect(Windows.spoken(.leftTwoThirds) == "on the left two thirds")
        #expect(Windows.spoken(.fill) == "filling the screen")
    }

    @Test func openAndSaveDialogsArentTheWindowToMove() {
        #expect(Windows.isFileDialog(identifier: "open-panel"))
        #expect(Windows.isFileDialog(identifier: "save-panel"))
        #expect(!Windows.isFileDialog(identifier: nil))
        #expect(!Windows.isFileDialog(identifier: "document-window"))
    }
}
