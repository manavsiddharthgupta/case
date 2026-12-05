import AppKit
@testable import NotchUI
import Testing

struct CursorPlacementTests {
    @Test func theTipIsOnThePoint() {
        let frame = CursorPanel.frame(pointingAt: CGPoint(x: 200, y: 100), mainScreenHeight: 900)
        let expected = CGRect(x: 197, y: 900 - 100 + 3 - 44, width: 76, height: 44)
        #expect(frame.equalTo(expected), "\(frame)")
    }
}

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
