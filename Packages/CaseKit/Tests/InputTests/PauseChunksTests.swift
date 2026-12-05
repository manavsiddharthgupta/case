@testable import Input
import os
import XCTest

final class PauseSegmenterTests: XCTestCase {
    static let rate = 16_000

    static func noise(_ milliseconds: Int, _ level: Float, _ seed: inout UInt32) -> [Float] {
        let amplitude = pow(10, level / 20) * Float(3).squareRoot()
        return (0..<milliseconds * rate / 1_000).map { _ in
            seed = seed &* 1_664_525 &+ 1_013_904_223
            return amplitude * (Float(seed >> 8) / Float(1 << 24) * 2 - 1)
        }
    }

    static func utterance(_ parts: [(Int, Int)], floor: Float) -> [Float] {
        var seed: UInt32 = 7
        var audio: [Float] = []
        func room(_ milliseconds: Int) {
            if floor.isFinite {
                audio += noise(milliseconds, floor, &seed)
            } else {
                audio += [Float](repeating: 0, count: milliseconds * rate / 1_000)
            }
        }
        for (speech, pause) in parts {
            var remaining = speech
            while remaining > 0 {
                let burst = remaining <= 360 ? remaining : 240
                audio += noise(burst, -20, &seed)
                remaining -= burst
                if remaining > 0 {
                    room(60)
                    remaining -= 60
                }
            }
            room(pause)
        }
        return audio
    }

    func cuts(_ audio: [Float], _ chunk: Int, _ segmenter: PauseSegmenter = PauseSegmenter()) -> [Int] {
        var segmenter = segmenter
        return stride(from: 0, to: audio.count, by: chunk).compactMap {
            segmenter.push(audio[$0..<min($0 + chunk, audio.count)])
        }.map { $0 * 1_000 / Self.rate }
    }

    func testCutsInTheMiddleOfAPauseAfterALongEnoughPiece() {
        XCTAssertEqual(cuts(Self.utterance([(4_000, 1_000), (2_000, 0)], floor: -70), 147), [4_300])
    }

    func testShortPiecesWaitForALaterPause() {
        XCTAssertEqual(cuts(Self.utterance([(800, 650), (800, 650), (2_000, 800), (500, 0)], floor: -70), 320), [5_200])
    }

    func testShortPausesSplitOnlyLongPieces() {
        XCTAssertEqual(cuts(Self.utterance([(5_000, 400), (4_000, 400), (1_000, 0)], floor: -70), 480), [9_550])
    }

    func testNoiseFloorAdaptsToRoomNoise() {
        XCTAssertEqual(cuts(Self.utterance([(4_000, 1_000), (4_000, 1_000), (500, 0)], floor: -40), 320).count, 2)
        var seed: UInt32 = 3
        XCTAssertEqual(cuts(Self.noise(20_000, -40, &seed), 320), [])
    }

    func testDigitalSilenceCountsAsAPauseAndSpeechStillRegistersAfterIt() {
        let found = cuts(Self.utterance([(4_000, 1_000), (4_000, 2_000), (4_000, 1_000), (500, 0)], floor: -.infinity), 512)
        XCTAssertEqual(found.count, 3)
        XCTAssertEqual(Array(found.prefix(2)), [4_300, 9_300])
    }

    func testLeadingSilenceAloneNeverCuts() {
        let audio = [Float](repeating: 0, count: Self.rate * 5) + Self.utterance([(2_000, 0)], floor: -70)
        XCTAssertEqual(cuts(audio, 320), [])
    }

    func testDictationSegmenterKeepsShortDictationsWholeAndCutsLongOnes() {
        XCTAssertEqual(cuts(Self.utterance([(4_000, 800), (4_000, 0)], floor: -70), 320, .dictation), [])
        XCTAssertEqual(cuts(Self.utterance([(12_500, 800), (13_000, 800), (4_000, 0)], floor: -70), 320, .dictation),
                       [12_830, 26_630])
    }

    func testMeetingSegmenterIgnoresBriefBreathsAndSyncsPieceStart() {
        let audio = Self.utterance([(3_500, 600), (4_400, 360), (1_500, 500), (2_000, 0)], floor: -70)
        var segmenter = PauseSegmenter.meeting
        var found: [Int] = []
        for start in stride(from: 0, to: audio.count, by: 320) {
            guard let cut = segmenter.push(audio[start..<min(start + 320, audio.count)]) else { continue }
            if cut < 6 * Self.rate { segmenter.setPieceStart(0) } else { found.append(cut * 1_000 / Self.rate) }
        }
        XCTAssertEqual(found, [10_600])
    }

    func testDictationWaitsForClausePausesAndRelaxesAfterEighteenSeconds() {
        for (parts, expected) in [
            ([(10_500, 800), (1_000, 0)], []),
            ([(12_500, 600), (1_000, 0)], []),
            ([(12_500, 660), (1_000, 0)], [12_830]),
            ([(18_500, 460), (1_000, 0)], []),
            ([(18_500, 480), (1_000, 0)], [18_740]),
        ] as [([(Int, Int)], [Int])] {
            XCTAssertEqual(cuts(Self.utterance(parts, floor: -70), 320, .dictation), expected, "\(parts)")
        }
    }
}

final class PauseChunksTests: XCTestCase {
    func utterance(_ parts: [(Int, Int)], floor: Float = -70) -> [Float] {
        PauseSegmenterTests.utterance(parts, floor: floor)
    }

    func labelled() -> (PauseChunks, OSAllocatedUnfairLock<[[Float]]>) {
        let given = OSAllocatedUnfairLock<[[Float]]>(initialState: [])
        let chunks = PauseChunks(read: { samples in
            given.withLock { given in
                given.append(samples)
                return "Chunk \(given.count - 1)."
            }
        })
        return (chunks, given)
    }

    func observe(_ chunks: PauseChunks, _ audio: [Float], by step: Int) {
        for start in stride(from: 0, to: audio.count, by: step) {
            chunks.observe(audio[start..<min(start + step, audio.count)])
        }
    }

    func testShortDictationsSubmitNothingAndFinishWithoutChunks() async {
        let (chunks, given) = labelled()
        let audio = utterance([(4_000, 600), (4_000, 0)])
        observe(chunks, audio, by: 320)
        XCTAssertEqual(chunks.submitted, 0)
        let finished = await chunks.finish(clipLength: audio.count)
        XCTAssertNil(finished)
        XCTAssertEqual(given.withLock(\.count), 0)
    }

    func testLongDictationsSealAndJoinChunksContiguouslyInOrder() async throws {
        let (chunks, _) = labelled()
        let audio = utterance([(12_500, 800), (13_000, 800), (4_000, 0)])
        observe(chunks, audio, by: 1_600)
        XCTAssertEqual(chunks.submitted, 2)
        let result = await chunks.finish(clipLength: audio.count)
        let finished = try XCTUnwrap(result)
        XCTAssertLessThan(finished.sealedEnd, audio.count)
        XCTAssertEqual(PauseCasing.join(finished.texts, tail: "Tail sentence."), "Chunk 0. Chunk 1. Tail sentence.")
    }

    func testInFlightCapKeepsTheQueueBoundedAndPreservesAudio() async throws {
        let gate = AsyncStream.makeStream(of: Void.self)
        let given = OSAllocatedUnfairLock<[[Float]]>(initialState: [])
        let chunks = PauseChunks(read: { samples in
            given.withLock { $0.append(samples) }
            for await _ in gate.stream { break }
            return "piece"
        })
        let audio = utterance([(13_000, 800), (13_000, 800), (13_000, 800), (2_000, 0)])
        chunks.observe(audio[...])
        XCTAssertEqual(chunks.submitted, PauseChunks.maxInFlight)
        gate.continuation.finish()
        let result = await chunks.finish(clipLength: audio.count)
        let finished = try XCTUnwrap(result)
        XCTAssertEqual(finished.texts, ["piece", "piece"])
        XCTAssertEqual(given.withLock(\.count), 2)
    }

    func testAFailedPieceMeansTheWholeClipIsRead() async {
        struct Failure: Error {}
        let chunks = PauseChunks(read: { _ in throw Failure() })
        let audio = utterance([(12_500, 800), (2_000, 0)])
        chunks.observe(audio[...])
        XCTAssertEqual(chunks.submitted, 1)
        let finished = await chunks.finish(clipLength: audio.count)
        XCTAssertNil(finished)
    }

    func testAPieceWithNoSpeechIsCoveredButNotRead() async throws {
        let read = OSAllocatedUnfairLock(initialState: 0)
        let chunks = PauseChunks(read: { _ in
            read.withLock { $0 += 1 }
            return "never"
        }, containsSpeech: { _ in false })
        let audio = utterance([(12_500, 800), (2_000, 0)])
        chunks.observe(audio[...])
        let result = await chunks.finish(clipLength: audio.count)
        let finished = try XCTUnwrap(result)
        XCTAssertEqual(finished.texts, [])
        XCTAssertEqual(finished.sealedEnd, 12_830 * 16)
        XCTAssertEqual(read.withLock(\.self), 0)
    }

    func testSealedChunkCapsQuietTailWithoutChangingCoverage() async throws {
        let (chunks, given) = labelled()
        let audio = utterance([(12_500, 800), (2_000, 0)], floor: -.infinity)
        chunks.observe(audio[...])
        let result = await chunks.finish(clipLength: audio.count)
        let finished = try XCTUnwrap(result)
        XCTAssertEqual(finished.sealedEnd, 12_830 * 16)
        let piece = Array(audio.prefix(finished.sealedEnd))
        let tailTrimmed = PauseChunks.trimTrailingSilence(piece)
        XCTAssertEqual(tailTrimmed.count, 12_500 * 16 + PauseChunks.quietTail)
        XCTAssertEqual(tailTrimmed, Array(audio.prefix(tailTrimmed.count)))
        XCTAssertEqual(given.withLock { $0 }, [PauseChunks.trimLeadingSilence(tailTrimmed)])

        let quiet = [Float](repeating: 0, count: 16_000)
        XCTAssertEqual(PauseChunks.trimTrailingSilence(quiet), quiet)
        let speech = utterance([(1_000, 0)])
        XCTAssertEqual(PauseChunks.trimTrailingSilence(speech), speech)
    }

    func testTrimLeadingSilenceCapsLeadInAndKeepsAllQuietSlices() {
        let audio = [Float](repeating: 0, count: 32_000) + utterance([(1_000, 0)])
        let trimmed = PauseChunks.trimLeadingSilence(audio)
        XCTAssertLessThan(trimmed.count, audio.count - 16_000, "2 s of leading silence comes down to about 100 ms")
        XCTAssertGreaterThanOrEqual(trimmed.count, 16_000 + PauseChunks.leadIn)
        let quiet = [Float](repeating: 0, count: 16_000)
        XCTAssertEqual(PauseChunks.trimLeadingSilence(quiet), quiet)
    }

    func testContinuousSpeechNeverLosesItsFinalThreeSeconds() {
        var seed: UInt32 = 17
        var audio = PauseSegmenterTests.noise(200, -45, &seed) + PauseSegmenterTests.noise(10_000, -20, &seed)
        let speechEnd = audio.count
        XCTAssertEqual(PauseChunks.trimTrailingSilence(audio).count, speechEnd)
        audio += PauseSegmenterTests.noise(800, -45, &seed)
        let trimmed = PauseChunks.trimTrailingSilence(audio)
        XCTAssertEqual(trimmed.count, speechEnd + PauseChunks.quietTail)
        XCTAssertEqual(trimmed, Array(audio.prefix(trimmed.count)))
    }
}

final class PauseCasingTests: XCTestCase {
    func join(_ previous: String, _ next: String, terms: [String] = []) -> String {
        PauseCasing.join([previous], tail: next, terms: terms)
    }

    func testJoinKeepsEnglishSpaces() {
        XCTAssertEqual(join("First sentence.", "Second sentence."), "First sentence. Second sentence.")
    }

    func testAnOrdinaryWordStartedMidSentenceLosesItsCapital() {
        for (previous, next, joined) in [
            ("along the lines that they", "No longer allow it.", "along the lines that they no longer allow it."),
            ("let someone know", "In the right place.", "let someone know in the right place."),
            ("maybe store", "These best practices.", "maybe store these best practices."),
            ("comparing to the phone", "Various other things.", "comparing to the phone various other things."),
            ("the big plan for", "Maybe you should.", "the big plan for maybe you should."),
            ("and then he said", "How will that work?", "and then he said how will that work?"),
            ("he told me", "It's fine.", "he told me it's fine."),
            ("he said", "\"Yeah, sure.\"", "he said \"yeah, sure.\""),
        ] {
            XCTAssertEqual(join(previous, next), joined)
        }
    }

    func testACapitalAfterASentenceEndIsKept() {
        for (previous, next, joined) in [
            ("finish the work.", "No longer needed.", "finish the work. No longer needed."),
            ("Is it done?", "No.", "Is it done? No."),
            ("we are done!", "Then we ship.", "we are done! Then we ship."),
            ("he said \"stop.\"", "Then left.", "he said \"stop.\" Then left."),
        ] {
            XCTAssertEqual(join(previous, next), joined)
        }
    }

    func testABogusPeriodAfterADanglingWordIsDropped() {
        for (previous, next, joined) in [
            ("we should probably do.", "Onboarding audits every so often.", "we should probably do onboarding audits every so often."),
            ("so it can easily.", "Audit that once in a while.", "so it can easily audit that once in a while."),
            ("that I think the old library got.", "named like this.", "that I think the old library got named like this."),
            ("send it to.", "the team first.", "send it to the team first."),
            ("ask about.", "my plan.", "ask about my plan."),
        ] {
            XCTAssertEqual(join(previous, next), joined)
        }
    }

    func testARealPeriodAfterADanglingWordIsKept() {
        for (previous, next, joined) in [
            ("I think we should.", "So let's start tomorrow.", "I think we should. So let's start tomorrow."),
            ("there are many opinions on this.", "So it would be good.", "there are many opinions on this. So it would be good."),
            ("I know he did.", "Wait for it.", "I know he did. Wait for it."),
            ("that is what it is.", "I agree.", "that is what it is. I agree."),
            ("we ship on Monday.", "Onboarding starts after.", "we ship on Monday. Onboarding starts after."),
        ] {
            XCTAssertEqual(join(previous, next), joined)
        }
    }

    func testPeriodsAfterAbbreviationsEllipsesAndQuotesAreNeverTouched() {
        for (previous, next) in [("we use etc.", "and more."), ("as in e.g.", "this one."), ("ask Mr.", "Smith about it."),
                                 ("and then.", "And then again."), ("he said \"do.\"", "Next."), ("we need 3.", "More items.")] {
            var joined = previous
            _ = PauseCasing.join(&joined, next, terms: [])
            XCTAssertEqual(joined, previous, "\(previous) keeps its period")
        }
    }

    func testNamesAcronymsCamelCaseAndIKeepTheirCapital() {
        for word in ["I", "I'm", "API", "URL", "PR", "OpenCode", "GitHub", "iOS", "Monday", "Friday", "English", "Apple",
                     "Rust", "September"] {
            XCTAssertTrue(PauseCasing.keepsCapital(word[...], terms: []), word)
        }
        for word in ["No", "In", "Maybe", "These", "Various", "Onboarding", "Audit"] {
            XCTAssertFalse(PauseCasing.keepsCapital(word[...], terms: []), word)
        }
        XCTAssertTrue(PauseCasing.keepsCapital("Alice", terms: ["Alice"]))
        XCTAssertTrue(PauseCasing.keepsCapital("Onboarding", terms: ["Onboarding audits"]))
        XCTAssertFalse(PauseCasing.keepsCapital("Alice", terms: []))
        XCTAssertEqual(join("talk to", "I think so."), "talk to I think so.")
        XCTAssertEqual(join("swap the", "API keys."), "swap the API keys.")
        XCTAssertEqual(join("ask", "Alice about it.", terms: ["Alice"]), "ask Alice about it.")
        XCTAssertEqual(join("and", "Not yet.", terms: ["Not"]), "and Not yet.")
    }

    func testALowercaseStartIsUntouched() {
        XCTAssertEqual(join("we should", "keep going."), "we should keep going.")
        XCTAssertEqual(join("I said", "\"3 items\"."), "I said \"3 items\".")
    }
}
