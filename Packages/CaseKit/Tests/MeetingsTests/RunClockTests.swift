@testable import Meetings
import Testing

/// Placing each side's sound on the meeting's clock.
struct RunClockTests {
    @Test func startsWhenTheFirstSoundIsHeard() {
        var clock = RunClock(sampleRate: 16000)
        #expect(clock.silenceBefore(heardAt: 12.5) == 0)
        #expect(clock.start == 12.5)
        #expect(clock.meetingTime(3) == 15.5)
    }

    @Test func steadySoundNeedsNoFilling() {
        var clock = RunClock(sampleRate: 16000)
        _ = clock.silenceBefore(heardAt: 0)
        clock.advance(1600)
        #expect(clock.silenceBefore(heardAt: 0.1) == 0)
        clock.advance(1600)
        #expect(clock.silenceBefore(heardAt: 0.3) == 0, "a little late is jitter")
    }

    @Test func aDroppedStretchIsFilledSoWhatFollowsLinesUp() {
        var clock = RunClock(sampleRate: 16000)
        _ = clock.silenceBefore(heardAt: 0)
        clock.advance(16000)
        #expect(clock.silenceBefore(heardAt: 3) == 32000, "two seconds went missing")
    }

    @Test func soundArrivingEarlyIsntRewound() {
        var clock = RunClock(sampleRate: 16000)
        _ = clock.silenceBefore(heardAt: 5)
        clock.advance(16000)
        #expect(clock.silenceBefore(heardAt: 5.5) == 0)
    }
}
