import Input
import Testing

struct HotkeyGestureTests {
    private var gesture = HotkeyGesture()

    private mutating func press() -> HotkeyGesture.Action? { gesture.modifiersChanged(hotkeyDown: true, extra: false) }
    private mutating func release() -> HotkeyGesture.Action? { gesture.modifiersChanged(hotkeyDown: false, extra: false) }

    @Test mutating func quickPressIsATap() {
        _ = press()
        #expect(release() == .tap)
    }

    @Test mutating func holdTalksUntilRelease() {
        _ = press()
        #expect(gesture.holdDelayPassed() == .holdBegan)
        #expect(release() == .holdEnded)
    }

    @Test mutating func keyDuringPressIsAShortcut() {
        _ = press()
        #expect(gesture.otherInput() == nil)
        #expect(gesture.holdDelayPassed() == nil)
        #expect(release() == nil)
    }

    @Test mutating func extraModifierIsAShortcut() {
        _ = press()
        #expect(gesture.modifiersChanged(hotkeyDown: true, extra: true) == nil)
        #expect(gesture.modifiersChanged(hotkeyDown: true, extra: false) == nil)
        #expect(release() == nil)
    }

    @Test mutating func shiftFirstIsAShortcut() {
        #expect(gesture.modifiersChanged(hotkeyDown: true, extra: true) == nil)
        #expect(release() == nil)
    }

    @Test mutating func keyDuringHoldCancelsListening() {
        _ = press()
        _ = gesture.holdDelayPassed()
        #expect(gesture.otherInput() == .holdCancelled)
        #expect(release() == nil)
    }

    @Test mutating func worksAgainAfterAShortcut() {
        _ = press()
        _ = gesture.otherInput()
        _ = release()
        _ = press()
        #expect(release() == .tap)
    }

    @Test mutating func typingWithoutHotkeyDoesNothing() {
        #expect(gesture.otherInput() == nil)
        _ = press()
        #expect(release() == .tap)
    }
}
