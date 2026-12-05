@testable import Input
import XCTest

final class DictationCaptureTests: XCTestCase {
    typealias Capture = DictationCapture
    let preRoll = DictationCapture.preRoll
    let tail = DictationCapture.postReleaseTail
    let maxTail = DictationCapture.maxReleaseTail
    let window = DictationCapture.Clip.window

    // MARK: Helpers

    func captureTime() -> CaptureInstant { CaptureInstant(nanos: 60_000_000_000) }

    func tone(_ amplitude: Float, _ count: Int) -> [Float] {
        (0..<count).map { amplitude * sin(2 * .pi * 220 * Float($0) / 16_000) }
    }

    func noise(_ dbfs: Float, _ count: Int) -> [Float] {
        let amplitude = pow(10, dbfs / 20)
        return (0..<count).map { $0 % 2 == 0 ? amplitude : -amplitude }
    }

    func speech(at dbfs: Float, _ count: Int) -> [Float] {
        tone(Float(2).squareRoot() * pow(10, dbfs / 20), count)
    }

    func clip(_ samples: [Float]) -> Capture.Clip { Capture.Clip(samples: samples) }

    func nearSilent(_ clip: Capture.Clip, detector: Bool? = nil) -> Bool {
        clip.isNearSilent { _ in detector }
    }

    func loudest(_ clip: Capture.Clip) -> Float { Capture.LevelGate(measuring: clip.released).loudest }

    func ingestChunks(_ capture: inout Capture, from: CaptureInstant, chunk: Duration, first: Int, count: Int) -> CaptureInstant {
        var through = from
        for index in 0..<count {
            through = through + chunk
            capture.ingest([Float](repeating: Float(first + index), count: samplesFor(chunk, rate: 16_000)), capturedThrough: through)
        }
        return through
    }

    func transcribed(_ finish: Capture.Finish, file: StaticString = #filePath, line: UInt = #line) throws -> Capture.Clip {
        guard case .transcribe(let clip) = finish else {
            XCTFail("expected transcription", file: file, line: line)
            throw XCTSkip()
        }
        return clip
    }

    // MARK: Silence gate

    func testSilenceGateDiscardsOnlyNearSilentCaptures() {
        XCTAssertTrue(nearSilent(clip([Float](repeating: 0, count: 16_000))))
        XCTAssertTrue(nearSilent(clip([])))
        XCTAssertTrue(nearSilent(clip(tone(0.000_7, 16_000))))
        XCTAssertTrue(nearSilent(clip([Float](repeating: 0.2, count: 16_000))))

        let quietSpeech = clip([Float](repeating: 0, count: 8_000) + tone(0.01, 1_600) + [Float](repeating: 0, count: 6_400))
        XCTAssertFalse(nearSilent(quietSpeech))
        XCTAssertEqual(loudest(quietSpeech), -43, accuracy: 0.5)
        XCTAssertFalse(nearSilent(clip(tone(0.1, 16_000))))
    }

    func testRelativeLevelGateKeepsQuietSpeechAboveTheNoiseFloor() {
        let quiet = clip(noise(-72, 16_000) + speech(at: -54, 16_000))
        let gate = Capture.LevelGate(measuring: quiet.released)
        XCTAssertTrue(gate.passes, "the relative path keeps it")
        XCTAssertGreaterThanOrEqual(gate.sustainedRunWindows, Capture.LevelGate.sustainedWindowsNeeded)
        XCTAssertLessThan(loudest(quiet), Capture.Clip.silenceThreshold)
        XCTAssertEqual(loudest(quiet), -54, accuracy: 1)
        XCTAssertTrue(nearSilent(quiet, detector: nil), "a quiet clip without a detector is discarded")
        XCTAssertFalse(nearSilent(quiet, detector: true), "the detector confirms the speech")
    }

    func testRelativeLevelGateDiscardsClicksAndConstantFloors() {
        XCTAssertTrue(nearSilent(clip(noise(-72, 16_320) + speech(at: -54, window))))
        XCTAssertTrue(nearSilent(clip(noise(-60, 32_000))))
    }

    func testRelativeLevelGateIgnoresScatteredClicks() {
        var samples = noise(-72, 3 * 16_000)
        for start in [10, 25, 40, 55, 70, 85].map({ $0 * window }) {
            samples.replaceSubrange(start..<start + 160, with: speech(at: -52, 160))
        }
        let gate = Capture.LevelGate(measuring: samples[...])
        XCTAssertLessThan(gate.sustainedRunWindows, Capture.LevelGate.sustainedWindowsNeeded)
        XCTAssertFalse(gate.passes)
        XCTAssertTrue(nearSilent(clip(samples)))
    }

    func testRelativeLevelGateIgnoresAZeroLeadBeforeRoomNoise() {
        let warmingUp = clip([Float](repeating: 0, count: 6_400) + noise(-62, 32_000))
        let gate = Capture.LevelGate(measuring: warmingUp.released)
        XCTAssertFalse(gate.passes, "the noise must not count against itself")
        XCTAssertGreaterThan(gate.noiseFloor ?? -200, -70)
        XCTAssertTrue(nearSilent(warmingUp, detector: nil))
        XCTAssertTrue(nearSilent(warmingUp, detector: true), "the level gate discards it first")
    }

    func testRelativeLevelGateClampsItsThresholdAtMinus66() {
        XCTAssertFalse(Capture.LevelGate(measuring: (noise(-82, 16_000) + speech(at: -70, 16_000))[...]).passes)
        XCTAssertTrue(Capture.LevelGate(measuring: (noise(-82, 16_000) + speech(at: -62, 16_000))[...]).passes)
    }

    func testRelativeLevelGateRequiresSixContiguousWindows() {
        let needed = Capture.LevelGate.sustainedWindowsNeeded
        XCTAssertEqual(needed, 6)
        for (windows, passes) in [(needed - 1, false), (needed, true)] {
            let samples = noise(-72, 40 * window) + speech(at: -54, windows * window)
            XCTAssertEqual(Capture.LevelGate(measuring: samples[...]).passes, passes, "\(windows) windows")
        }
    }

    func testRelativeLevelGateBridgesOneQuietWindowPerGap() {
        for lead in [40, 41] {
            let loud3 = speech(at: -54, 3 * window), quiet1 = noise(-72, window)
            let bridged = noise(-72, lead * window) + loud3 + quiet1 + loud3
            XCTAssertTrue(Capture.LevelGate(measuring: bridged[...]).passes, "\(lead) lead windows")
            let broken = noise(-72, lead * window) + loud3 + noise(-72, 2 * window) + loud3
            XCTAssertFalse(Capture.LevelGate(measuring: broken[...]).passes, "\(lead) lead windows")
            let bridgedTwice = noise(-72, lead * window) + loud3 + quiet1 + speech(at: -54, 2 * window) + quiet1 + loud3
            XCTAssertTrue(Capture.LevelGate(measuring: bridgedTwice[...]).passes, "\(lead) lead windows")
        }
    }

    func testLongestRunBridgesOneQuietWindowPerGap() {
        let threshold: Float = -60, loud: Float = -40, quiet: Float = -80
        XCTAssertEqual(Capture.LevelGate.longestRun([quiet, quiet, quiet, loud, loud], threshold: threshold), 2)
        XCTAssertEqual(Capture.LevelGate.longestRun([quiet, quiet, quiet, loud, quiet, loud], threshold: threshold), 2)
        XCTAssertEqual(Capture.LevelGate.longestRun([quiet, quiet, quiet, quiet, loud, quiet, loud], threshold: threshold), 2)
        XCTAssertEqual(Capture.LevelGate.longestRun([loud, loud, quiet, loud, quiet, loud, loud, loud], threshold: threshold), 6)
        XCTAssertEqual(Capture.LevelGate.longestRun([loud, loud, quiet, quiet, loud, loud, loud], threshold: threshold), 3)
    }

    func testSpeechDetectorDiscardsLoudCapturesWithoutSpeech() {
        XCTAssertFalse(nearSilent(clip(tone(0.1, 16_000))))
        XCTAssertTrue(nearSilent(clip(tone(0.1, 16_000)), detector: false))
        XCTAssertFalse(nearSilent(clip(tone(0.1, 16_000)), detector: true))
        XCTAssertTrue(nearSilent(clip([Float](repeating: 0, count: 16_000)), detector: true))
    }

    // MARK: Pre-roll and finish

    func testQuickTapDiscards() {
        var capture = Capture()
        let start = captureTime()
        capture.start(pressedAt: start)
        capture.ingest([Float](repeating: 0.5, count: 1_600), capturedThrough: start + .milliseconds(100))
        guard case .discard = capture.finish(endedAt: start + .milliseconds(100)) else { return XCTFail("a tap discards") }
    }

    func testDelayedPressReconstructsAudioFromTheOriginalBoundary() throws {
        var capture = Capture()
        let origin = captureTime()
        for index in 1...16 {
            capture.ingest([Float](repeating: Float(index), count: 1_600), capturedThrough: origin + .milliseconds(index * 100))
        }
        capture.start(pressedAt: origin + .seconds(1))
        for index in 17...20 {
            capture.ingest([Float](repeating: Float(index), count: 1_600), capturedThrough: origin + .milliseconds(index * 100))
        }
        let clip = try transcribed(capture.finish(endedAt: origin + .milliseconds(1_800)))
        XCTAssertEqual(clip.durationMilliseconds, 1_250)
        XCTAssertEqual(clip.samples.first, 6)
    }

    func testAPressInsideALargeChunkKeepsExactlyThePreRoll() throws {
        var capture = Capture()
        var through = ingestChunks(&capture, from: captureTime(), chunk: .milliseconds(500), first: 1, count: 2)
        let pressed = through + .milliseconds(300)
        capture.start(aheadOfAudioAt: pressed, preRoll: preRoll)
        XCTAssertEqual(capture.recording?.samples, [Float](repeating: 2, count: 2_400))
        through = ingestChunks(&capture, from: through, chunk: .milliseconds(500), first: 3, count: 2)
        var clip = try transcribed(capture.finish(endedAt: through))
        XCTAssertEqual(clip.durationMilliseconds, 450 + 700)
        XCTAssertEqual(clip.pressSamples, 7_200)
        XCTAssertEqual(clip.samples.filter { $0 == 2 }.count, 2_400)

        capture = Capture()
        through = ingestChunks(&capture, from: captureTime(), chunk: .seconds(1), first: 1, count: 1)
        let late = through + .milliseconds(800)
        capture.start(aheadOfAudioAt: late, preRoll: preRoll)
        XCTAssertEqual(capture.recording?.samples, [])
        _ = ingestChunks(&capture, from: through, chunk: .seconds(1), first: 2, count: 2)
        clip = try transcribed(capture.finish(endedAt: late + .seconds(1)))
        XCTAssertEqual(clip.durationMilliseconds, 450 + 1_000)
        XCTAssertEqual(clip.samples.first, 2)
        XCTAssertEqual(clip.samples.filter { $0 == 2 }.count, 10_400)
    }

    func testAPressAheadOfLargeChunksMeasuresTheHoldFromThePress() {
        var tap = Capture()
        let through = ingestChunks(&tap, from: captureTime(), chunk: .seconds(1), first: 1, count: 1)
        let pressed = through + .milliseconds(800)
        tap.start(aheadOfAudioAt: pressed, preRoll: preRoll)
        _ = ingestChunks(&tap, from: through, chunk: .seconds(1), first: 2, count: 1)
        guard case .discard = tap.finish(endedAt: pressed + .milliseconds(299)) else { return XCTFail("a tap discards") }

        var held = Capture()
        _ = ingestChunks(&held, from: captureTime(), chunk: .seconds(1), first: 1, count: 1)
        held.start(aheadOfAudioAt: pressed, preRoll: preRoll)
        XCTAssertTrue(held.wouldTranscribe(endedAt: pressed + Capture.minimumHold))
    }

    func testDelayedReleaseRemovesAudioCapturedAfterThePhysicalRelease() throws {
        var capture = Capture()
        let origin = captureTime()
        capture.ingest([Float](repeating: 0.25, count: 16_000), capturedThrough: origin)
        capture.start(pressedAt: origin)
        for index in 1...12 {
            capture.ingest([Float](repeating: Float(index), count: 1_600), capturedThrough: origin + .milliseconds(index * 100))
        }
        let clip = try transcribed(capture.finish(endedAt: origin + .seconds(1)))
        XCTAssertEqual(clip.durationMilliseconds, 1_450)
        XCTAssertFalse(clip.samples.contains(11))
        XCTAssertFalse(clip.samples.contains(12))
    }

    func testReleaseTailKeepsAudioThroughTheTailAndNoFurther() throws {
        var capture = Capture()
        let origin = captureTime()
        capture.ingest([Float](repeating: 0.25, count: 16_000), capturedThrough: origin)
        capture.start(pressedAt: origin)
        for index in 1...14 {
            capture.ingest([Float](repeating: Float(index), count: 1_600), capturedThrough: origin + .milliseconds(index * 100))
        }
        let clip = try transcribed(capture.finish(endedAt: origin + .seconds(1), tail: tail))
        XCTAssertEqual(clip.durationMilliseconds, 1_650)
        XCTAssertEqual(clip.samples.last, 12)
        XCTAssertFalse(clip.samples.contains(13))
        XCTAssertEqual(clip.tailSamples, 3_200)
    }

    func testTheStopToneInTheTailDoesNotMakeSilenceTranscribe() throws {
        var capture = Capture()
        let origin = captureTime()
        capture.start(pressedAt: origin)
        let released = origin + .seconds(1)
        capture.ingest([Float](repeating: 0, count: 16_000), capturedThrough: released)
        capture.ingest(tone(0.1, 3_200), capturedThrough: released + tail)
        let clip = try transcribed(capture.finish(endedAt: released, tail: tail))
        XCTAssertEqual(clip.durationMilliseconds, 1_200)
        XCTAssertTrue(nearSilent(clip))
    }

    func testShortTapDiscardsOnItsPhysicalReleaseDespiteTheTail() {
        let origin = captureTime()
        var capture = Capture()
        capture.start(pressedAt: origin)
        capture.ingest([Float](repeating: 0.5, count: 16_000), capturedThrough: origin + .seconds(1))
        XCTAssertFalse(capture.wouldTranscribe(endedAt: origin + .milliseconds(299)))
        guard case .discard = capture.finish(endedAt: origin + .milliseconds(299), tail: tail) else { return XCTFail("a tap discards") }
        XCTAssertFalse(capture.isRecording)
    }

    // MARK: Release tail

    func releaseTail(_ sound: (Double) -> Float, stopTone: Duration = .zero,
                     file: StaticString = #filePath, line: UInt = #line) throws -> (tail: Duration, waited: Duration, clip: Capture.Clip) {
        var capture = Capture()
        let origin = captureTime()
        capture.ingest([Float](repeating: 0, count: 16_000), capturedThrough: origin)
        capture.start(pressedAt: origin)
        let released = origin + .seconds(1)
        for chunk in 1...100 {
            let start = (chunk - 1) * 320
            capture.ingest((start..<start + 320).map { sound(Double($0) / 16 - 1_000) }, capturedThrough: origin + .milliseconds(chunk * 20))
            let through = origin + .milliseconds(chunk * 20)
            guard through >= released else { continue }
            switch capture.releaseTail(endedAt: released, tone: stopTone) {
            case .waiting(let growing):
                XCTAssertTrue(growing || through < released + tail, "the base tail waits for its own audio only", file: file, line: line)
            case .through(let kept):
                let clip = try transcribed(capture.finish(endedAt: released, tail: kept), file: file, line: line)
                return (kept, through.duration(since: released), clip)
            }
        }
        XCTFail("the tail never settled", file: file, line: line)
        throw XCTSkip()
    }

    func voice(_ from: Double, _ to: Double) -> (Double) -> Float {
        { ms in (from..<to).contains(ms) ? Float(0.3 * sin(2 * .pi * 180 * ms / 1_000)) : 0 }
    }

    func voiced(_ clip: Capture.Clip, from: Int, to: Int, above: Float = 0.1) -> Bool {
        clip.samples[from * 16..<to * 16].contains { abs($0) > above }
    }

    func testAWordSaidThroughTheReleaseKeepsTheTailOpenUntilItEnds() throws {
        let (kept, waited, clip) = try releaseTail(voice(-800, 350))
        XCTAssertTrue((Duration.milliseconds(500)...Duration.milliseconds(540)).contains(kept), "\(kept)")
        XCTAssertLessThanOrEqual(waited, kept + .milliseconds(40))
        let wordEnd = (450 + 1_000 + 340) * 16
        XCTAssertGreaterThan(clip.samples.count, wordEnd)
        XCTAssertTrue(clip.samples[wordEnd - 320..<wordEnd].contains { abs($0) > 0.1 })
    }

    func testAReleaseAfterTheSpeechKeepsTheBaseTailWithoutWaitingLonger() throws {
        let (kept, waited, clip) = try releaseTail(voice(-800, -60))
        XCTAssertEqual(kept, tail)
        XCTAssertEqual(waited, tail)
        XCTAssertEqual(clip.durationMilliseconds, 1_650)
    }

    func testAQuietReleaseSavesAtLeast120MillisecondsOfTailWait() throws {
        let (kept, waited, clip) = try releaseTail(voice(-800, -220))
        XCTAssertEqual(kept, .milliseconds(40))
        XCTAssertLessThanOrEqual(waited, .milliseconds(80))
        XCTAssertEqual(clip.durationMilliseconds, 1_490)
        XCTAssertTrue(voiced(clip, from: 450 + 760, to: 450 + 780))
    }

    func testReleaseTailLatencyBudget() throws {
        var waits: [Duration] = []
        for pause in [180.0, 200, 220, 250, 300] {
            let (kept, waited, _) = try releaseTail(voice(-800, -pause))
            XCTAssertEqual(kept, .milliseconds(40))
            waits.append(waited)
        }
        waits.sort()
        XCTAssertLessThanOrEqual(waits[waits.count / 2], .milliseconds(80))
        XCTAssertGreaterThanOrEqual(tail - waits[waits.count - 1], .milliseconds(120))
    }

    func testAShortPauseOnlyReceivesItsMeasuredSilenceCredit() throws {
        let (kept, waited, _) = try releaseTail(voice(-800, -120))
        XCTAssertTrue((Duration.milliseconds(80)...Duration.milliseconds(120)).contains(kept), "\(kept)")
        XCTAssertTrue(waited >= kept && waited <= kept + .milliseconds(40), "\(waited)")
    }

    func testRenewedEnergyAfterKeyUpCancelsTheShortTail() throws {
        let first = voice(-800, -220), second = voice(20, 170)
        let (kept, _, clip) = try releaseTail { first($0) + second($0) }
        XCTAssertGreaterThanOrEqual(kept, tail)
        XCTAssertTrue(voiced(clip, from: 450 + 1_140, to: 450 + 1_160))
    }

    func testLowSNRTrailingConsonantsAreNotTreatedAsQuiet() throws {
        func oscillation(_ ms: Double, _ db: Double, _ hz: Double) -> Float {
            Float(pow(10, db / 20) * 2.0.squareRoot() * sin(2 * .pi * hz * ms / 1_000))
        }
        let speech = voice(-800, -220)
        for onset in [-80.0, 0, 20] {
            let (kept, waited, clip) = try releaseTail { ms in
                oscillation(ms, -78, 90) + speech(ms) + ((onset..<170).contains(ms) ? oscillation(ms, -67, 2_400) : 0)
            }
            XCTAssertEqual(kept, tail, "onset \(onset)")
            XCTAssertGreaterThanOrEqual(waited, tail)
            XCTAssertTrue(voiced(clip, from: 450 + 1_140, to: 450 + 1_160, above: 0.000_4))
        }
    }

    func testQuietTailWaitsForClassifiedAudio() {
        var capture = Capture()
        let origin = captureTime()
        capture.start(pressedAt: origin)
        let released = origin + .seconds(1)
        let speech = voice(-800, -220)
        var decided: (Duration, Duration)?
        for chunk in 1...65 {
            let samples = ((chunk - 1) * 320..<chunk * 320).map { speech(Double($0) / 16 - 1_000) }
            let through = origin + .milliseconds(chunk * 20)
            capture.ingest(samples, capturedThrough: through)
            if through >= released, case .through(let kept) = capture.releaseTail(endedAt: released) {
                decided = (kept, through.duration(since: released))
                break
            }
        }
        XCTAssertEqual(decided?.0, .milliseconds(40))
        XCTAssertLessThanOrEqual(decided?.1 ?? .seconds(1), .milliseconds(160))
    }

    func testSpeechThatCarriesOnStopsTheTailAtItsCap() throws {
        let (kept, waited, clip) = try releaseTail(voice(-800, 5_000))
        XCTAssertEqual(kept, maxTail)
        XCTAssertEqual(waited, maxTail)
        XCTAssertEqual(clip.durationMilliseconds, 2_050)
    }

    func testTheStopToneOrAKeyClickNeverGrowsTheTail() throws {
        let speech = voice(-800, -60)
        let stopTone = Duration.milliseconds(225)
        let withTone = { (ms: Double) -> Float in
            let tone: Float = (30..<255).contains(ms)
                ? Float(0.4 * (1 - (ms - 30) / 225) * sin(2 * .pi * 880 * ms / 1_000)) : 0
            return speech(ms) + tone
        }
        XCTAssertEqual(try releaseTail(withTone, stopTone: stopTone).tail, tail)

        let withClick = { (ms: Double) -> Float in
            let click: Float = (185..<200).contains(ms) ? (Int(ms * 16) % 2 == 0 ? 0.8 : -0.8) : 0
            return speech(ms) + click
        }
        let clicked = try releaseTail(withClick, stopTone: stopTone)
        XCTAssertEqual(clicked.tail, tail)
        XCTAssertEqual(clicked.waited, tail)

        let later = voice(150, 450)
        XCTAssertGreaterThan(try releaseTail({ withTone($0) + later($0) }, stopTone: stopTone).tail, .milliseconds(450))
    }

    // MARK: Ring

    func testTheRingKeepsTheNewestSamplesInOrder() {
        var ring = SampleRing(capacity: 4)
        ring.append([1, 2, 3])
        XCTAssertEqual(ring.last(5), [1, 2, 3])
        ring.append([4, 5, 6])
        XCTAssertEqual(ring.last(4), [3, 4, 5, 6])
        XCTAssertEqual(ring.last(2), [5, 6])
        ring.append([7, 8, 9, 10, 11])
        XCTAssertEqual(ring.last(4), [8, 9, 10, 11])
    }
}
