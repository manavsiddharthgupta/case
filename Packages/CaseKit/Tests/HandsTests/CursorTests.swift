import AppKit
@testable import Hands
import Testing

/// The cursor's moves reach the one listener, and stop mattering once nobody listens.
@Suite(.serialized)
struct CursorTests {
    @Test func hidingReachesTheListener() async {
        let moves = Control.cursorMoves()
        Control.hideCursor()
        var iterator = moves.makeAsyncIterator()
        #expect(await iterator.next() == .away)
    }

    @Test func escHidesTheCursor() async {
        let moves = Control.cursorMoves()
        Control.stop()
        Control.resume()
        var iterator = moves.makeAsyncIterator()
        #expect(await iterator.next() == .away)
    }

    @Test func aNewListenerReplacesTheLast() async {
        let first = Control.cursorMoves()
        let second = Control.cursorMoves()
        var iterator = first.makeAsyncIterator()
        #expect(await iterator.next() == nil, "the first one is finished")
        #expect(Control.isCursorShown)
        withExtendedLifetime(second) {}
    }

    @Test func afterEscNothingIsPointedAt() async {
        let moves = Control.cursorMoves()
        Control.stop()
        defer { Control.resume() }
        await #expect(throws: Control.Stopped.self) { try await Control.pointCursor(at: CGPoint(x: 10, y: 10), in: 1) }
        withExtendedLifetime(moves) {}
    }

    @Test func itGoesWhenNoStepFollows() async {
        let moves = Control.cursorMoves()
        var heard = moves.makeAsyncIterator()
        Control.showCursor(at: CGPoint(x: 10, y: 10), over: 1, idle: .milliseconds(50))
        #expect(await heard.next() == .to(CGPoint(x: 10, y: 10)))
        #expect(await heard.next() == .away)
    }

    @Test func itGoesWhenTheUserGoesToAnotherApp() async {
        let moves = Control.cursorMoves()
        var heard = moves.makeAsyncIterator()
        Control.showCursor(at: CGPoint(x: 10, y: 10), over: 1, idle: .seconds(30))
        #expect(await heard.next() == .to(CGPoint(x: 10, y: 10)))
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.didActivateApplicationNotification, object: nil,
                                                   userInfo: [NSWorkspace.applicationUserInfoKey: NSRunningApplication.current])
        #expect(await heard.next() == .away)
    }

    @Test func keysPointAtAFieldButNotAWholePage() {
        let window = CGRect(x: 0, y: 0, width: 1200, height: 800)
        #expect(Control.isSmallPart(CGRect(x: 100, y: 100, width: 300, height: 30), of: window))
        #expect(!Control.isSmallPart(CGRect(x: 0, y: 80, width: 1200, height: 720), of: window))
    }

    @Test func scrollingPointsAtAListButNotAWholePage() {
        let window = CGRect(x: 0, y: 0, width: 1200, height: 800)
        #expect(!Control.isMostOf(window, CGRect(x: 0, y: 80, width: 360, height: 720)), "a sidebar list")
        #expect(Control.isMostOf(window, CGRect(x: 0, y: 80, width: 1200, height: 720)), "the page")
    }

    @Test func withNobodyListeningActionsDontWait() async {
        do { _ = Control.cursorMoves() }   // dropped at once, so it ends
        try? await Task.sleep(for: .milliseconds(50))
        #expect(!Control.isCursorShown)
    }
}
