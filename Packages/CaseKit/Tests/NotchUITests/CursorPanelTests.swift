import AppKit
@testable import NotchUI
import Testing

/// The cursor's tip sits exactly on the point it's given, from the top-left of the main screen.
struct CursorPlacementTests {
    @Test func theTipIsOnThePoint() {
        let frame = CursorPanel.frame(pointingAt: CGPoint(x: 200, y: 100), mainScreenHeight: 900)
        // AppKit counts up from the bottom: the panel's top is 100 points below the screen's top, less the tip's room.
        let expected = CGRect(x: 197, y: 900 - 100 + 3 - 44, width: 76, height: 44)
        #expect(frame.equalTo(expected), "\(frame)")
    }
}

/// A move that comes while the cursor fades out brings it back, so it never acts unseen.
@MainActor struct CursorFadeTests {
    @Test func aMoveDuringItsFadeBringsItBack() async throws {
        let panel = CursorPanel()
        panel.move(to: CGPoint(x: 200, y: 200), glide: .milliseconds(250))
        try await Task.sleep(for: .seconds(0.4))
        panel.hide()
        try await Task.sleep(for: .seconds(0.1))
        #expect(panel.alphaValue > 0 && panel.alphaValue < 1, "still fading")
        panel.move(to: CGPoint(x: 300, y: 300), glide: .milliseconds(250))
        try await Task.sleep(for: .seconds(0.8))
        #expect(panel.alphaValue == 1)
        #expect(panel.isVisible)
        panel.orderOut(nil)
    }
}
