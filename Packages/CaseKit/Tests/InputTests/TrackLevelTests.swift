import Foundation
@testable import Input
import Testing

struct TrackLevelTests {
    static func noise(_ db: Float, _ count: Int) -> [Float] {
        let amplitude = pow(10, db / 20) * Float(3).squareRoot()
        var seed: UInt32 = 7
        return (0..<count).map { _ in
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return amplitude * (Float(seed >> 8) / Float(1 << 24) * 2 - 1)
        }
    }

    static func feed(_ level: inout TrackLevel, seconds: Float, db: Float) {
        let samples = noise(db, Int(seconds * Float(TrackLevel.block)))
        for start in stride(from: 0, to: samples.count, by: TrackLevel.frame) {
            level.hear(samples[start..<min(start + TrackLevel.frame, samples.count)])
        }
    }

    static func decibels(_ gain: Float) -> Float { 20 * log10(gain) }

    static func loud(_ samples: [Float]) -> Float {
        var level = TrackLevel()
        for start in stride(from: 0, to: samples.count, by: TrackLevel.frame) { level.hear(samples[start..<min(start + TrackLevel.frame, samples.count)]) }
        return level.loudDB!
    }

    @Test func aNormalTrackIsLeftAlone() {
        var level = TrackLevel()
        Self.feed(&level, seconds: 4, db: -50)
        Self.feed(&level, seconds: 0.3, db: -20)
        Self.feed(&level, seconds: 5.7, db: -50)
        #expect(level.gain == 1)
        Self.feed(&level, seconds: 30, db: -50)
        #expect(level.gain == 1)
    }

    @Test func aLoudWordLeavesTheWindowAfterAMinute() {
        var level = TrackLevel()
        Self.feed(&level, seconds: 4, db: -50)
        Self.feed(&level, seconds: 0.3, db: -20)
        Self.feed(&level, seconds: 61, db: -50)
        #expect(Self.decibels(level.gain) > 25)
    }

    @Test func aQuietTrackIsRaisedToTheTarget() {
        var level = TrackLevel()
        Self.feed(&level, seconds: 10, db: -48)
        #expect(abs(Self.decibels(level.gain) - 28) < 1)
        var samples = Self.noise(-48, TrackLevel.block)
        TrackLevel.raise(&samples, by: level.gain)
        #expect(abs(Self.loud(samples) - TrackLevel.targetDB) < 1)
    }

    @Test func aNearSilentTrackIsLeftAsItIs() {
        var level = TrackLevel()
        Self.feed(&level, seconds: 10, db: -70)
        #expect(level.gain == 1)
        let original = Self.noise(-70, TrackLevel.block)
        var samples = original
        TrackLevel.raise(&samples, by: level.gain)
        #expect(samples == original)
    }

    @Test func theRaiseStopsAtThirtyDecibels() {
        var level = TrackLevel()
        Self.feed(&level, seconds: 10, db: -56)
        #expect(abs(Self.decibels(level.gain) - TrackLevel.maxGainDB) < 0.5)
    }

    @Test func oneClickDoesNotMakeAQuietTrackNormal() {
        let quiet = Self.noise(-48, 10 * TrackLevel.block)
        var clicked = quiet
        clicked[TrackLevel.frame * 3 + 7] = 0.9
        func decision(_ samples: [Float]) -> Float {
            var level = TrackLevel()
            for start in stride(from: 0, to: samples.count, by: TrackLevel.frame) { level.hear(samples[start..<start + TrackLevel.frame]) }
            return Self.decibels(level.gain)
        }
        #expect(decision(clicked) > 25)
        #expect(abs(decision(clicked) - decision(quiet)) < 1)
    }

    @Test func aRaisedPeakStaysUnderMinusOneDecibel() {
        var level = TrackLevel()
        Self.feed(&level, seconds: 10, db: -48)
        var samples = Self.noise(-48, TrackLevel.block / 2)
        samples[3] = 0.3
        TrackLevel.raise(&samples, by: level.gain)
        let peak = samples.map(abs).max()!
        #expect(abs(peak - TrackLevel.maxPeak) < 1e-4)
        #expect(samples[3] == peak)
    }

    @Test func aLoudPieceIsNeverMadeQuieter() {
        var samples: [Float] = [0.95, -0.95]
        TrackLevel.raise(&samples, by: 10)
        #expect(samples == [0.95, -0.95])
    }
}
