import AVFoundation
import Foundation
@testable import Input
import os
import Testing

struct MeetingChunkerTests {
    static let rate = MeetingChunker.rate

    static func tone(_ seconds: Double) -> [Float] {
        (0..<Int(seconds * Double(rate))).map { 0.3 * sin(Float($0) * 0.07) * (1 + 0.5 * sin(Float($0) * 0.0009)) }
    }

    static func quiet(_ seconds: Double) -> [Float] {
        [Float](repeating: 0, count: Int(seconds * Double(rate)))
    }

    @Test func cutsAtTheFirstPauseAfterSixSeconds() {
        var chunker = MeetingChunker()
        let chunks = chunker.push(Self.tone(4) + Self.quiet(0.8) + Self.tone(3) + Self.quiet(0.8) + Self.tone(2))
        #expect(chunks.count == 1)
        let first = chunks[0]
        #expect(first.start == 0 && first.overlap == 0 && first.tail == 0)
        #expect(Double(first.samples.count) / Double(Self.rate) > 7.5)
        let rest = chunker.finish()
        #expect(rest?.start == first.samples.count)
    }

    @Test func aLongStretchWithoutAPauseIsCutWithAnOverlap() {
        var chunker = MeetingChunker()
        let chunks = chunker.push(Self.quiet(0.5) + Self.tone(30))
        #expect(chunks.count == 2)
        #expect(chunks[0].samples.count == MeetingChunker.maximum)
        #expect(chunks[0].tail == MeetingChunker.overlapLength)
        #expect(chunks[1].start == MeetingChunker.maximum - MeetingChunker.overlapLength)
        #expect(chunks[1].overlap == MeetingChunker.overlapLength)
    }

    @Test func aQuietMicrophoneIsRaisedAndTheCallIsNot() {
        let quiet = MeetingChunkerTests.quiet(0.5) + MeetingChunkerTests.tone(8).map { $0 * 0.01 }
        var mic = MeetingChunker(raisesQuiet: true)
        var call = MeetingChunker()
        _ = mic.push(quiet)
        _ = call.push(quiet)
        let raised = mic.finish()!.samples.map(abs).max()!
        let asHeard = call.finish()!.samples.map(abs).max()!
        #expect(asHeard < 0.01)
        #expect(raised > asHeard * 10 && raised <= TrackLevel.maxPeak + 0.001)
    }

    @Test func silenceIsSilent() {
        #expect(MeetingChunker.silent(Self.quiet(1)))
        #expect(!MeetingChunker.silent(Self.tone(1)))
    }

    @Test func aShortTailIsDropped() {
        var chunker = MeetingChunker()
        _ = chunker.push(Self.tone(0.2))
        #expect(chunker.finish() == nil)
    }
}

struct MeetingReaderTests {
    typealias Word = Parakeet.TimedWord

    static func words(_ text: String, from start: Double, step: Double = 0.3) -> [Word] {
        text.split(separator: " ").enumerated().map { index, word in
            Word(text: String(word), start: start + Double(index) * step, end: start + Double(index) * step + 0.25)
        }
    }

    @Test func sentencesSplitAtFullStopsAndLongPauses() {
        let words = Self.words("We ship Friday. Then", from: 0) + Self.words("the beta goes out", from: 3)
        let groups = MeetingReader.sentenceGroups(words)
        #expect(groups.map { words[$0].map(\.text).joined(separator: " ") } == ["We ship Friday.", "Then", "the beta goes out"])
    }

    @Test func anOverlapIsSplicedOnASharedWord() {
        let previous = Self.words("so we should ship the beta", from: 10.4, step: 0.4)
        let chunk = MeetingChunk(start: 11 * 16_000, overlap: 2 * 16_000, tail: 0, samples: [Float](repeating: 0, count: 6 * 16_000))
        let incoming = Self.words("should ship the beta on Friday", from: 0.2, step: 0.4)
        let joined = MeetingReader.accept(incoming, of: chunk, after: previous)
        #expect(joined.map(\.text).joined(separator: " ") == "so we should ship the beta on Friday")
    }

    @Test func withoutASharedWordTheOverlapSplitsInTheMiddle() {
        let previous = Self.words("alpha bravo charlie delta", from: 11, step: 0.5)
        let chunk = MeetingChunk(start: 11 * 16_000, overlap: 2 * 16_000, tail: 0, samples: [Float](repeating: 0, count: 6 * 16_000))
        let incoming = Self.words("echo foxtrot golf hotel", from: 0, step: 0.5)
        let joined = MeetingReader.accept(incoming, of: chunk, after: previous)
        #expect(joined.map(\.text) == ["alpha", "bravo", "golf", "hotel"])
    }

    @Test func linesComeInOrderAndTheLastWaitsForFinish() async {
        let lines = OSAllocatedUnfairLock<[MeetingReader.Line]>(initialState: [])
        let reader = MeetingReader(read: { samples in
            Self.words("hello there everyone.", from: 0.5)
        }, containsSpeech: { _ in true }) { line in lines.withLock { $0.append(line) } }
        let speech = MeetingChunkerTests.quiet(0.5) + MeetingChunkerTests.tone(7) + MeetingChunkerTests.quiet(0.8)
        reader.take(speech + MeetingChunkerTests.tone(2))
        await reader.finish()
        let heard = lines.withLock { $0 }
        #expect(heard.map(\.text) == ["hello there everyone.", "hello there everyone."])
        #expect(heard[0].start == 0.5)
        #expect(heard[1].start > 7)
    }

    static func write(_ samples: [Float], to file: URL) throws {
        let output = try AVAudioFile(forWriting: file, settings: SpeechAudio.format.settings, commonFormat: .pcmFormatFloat32, interleaved: false)
        for start in stride(from: 0, to: samples.count, by: 16_000) {
            try output.write(from: SpeechAudio.buffer(samples[start..<min(start + 16_000, samples.count)])!)
        }
    }

    @Test func fallingFarBehindSkipsTheOldestAudioAndSaysSo() async {
        let reads = OSAllocatedUnfairLock(initialState: 0)
        let reader = MeetingReader(maxBacklog: MeetingChunker.rate * 20, read: { _ in
            reads.withLock { $0 += 1 }
            try await Task.sleep(for: .milliseconds(300))
            return []
        }, containsSpeech: { _ in true }) { _ in }
        let speech = MeetingChunkerTests.quiet(0.5) + MeetingChunkerTests.tone(7) + MeetingChunkerTests.quiet(0.8)
        for _ in 0..<12 { reader.take(speech) }
        #expect(reader.isIncomplete)
        #expect(reader.backlog <= MeetingChunker.rate * 20)
        await reader.finish()
        #expect(reads.withLock { $0 } < 12)
    }

    @Test func keepingUpIsComplete() async {
        let reader = MeetingReader(maxBacklog: MeetingChunker.rate * 120, read: { _ in [] }, containsSpeech: { _ in true }) { _ in }
        reader.take(MeetingChunkerTests.quiet(0.5) + MeetingChunkerTests.tone(30))
        await reader.finish()
        #expect(!reader.isIncomplete)
    }

    @Test func aPieceThatFailsMakesTheSideIncomplete() async {
        let reader = MeetingReader(read: { _ in throw CancellationError() }, containsSpeech: { _ in true }) { _ in }
        reader.take(MeetingChunkerTests.quiet(0.5) + MeetingChunkerTests.tone(8))
        await reader.finish()
        #expect(reader.isIncomplete)
    }

    @Test func aRecordingIsReadAgainFromItsFile() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "case-reread-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: file) }
        let speech = MeetingChunkerTests.quiet(0.5) + MeetingChunkerTests.tone(7) + MeetingChunkerTests.quiet(0.8)
        try Self.write(speech + speech + speech, to: file)
        let lines = OSAllocatedUnfairLock<[MeetingReader.Line]>(initialState: [])
        let reader = MeetingReader(read: { _ in Self.words("hello there.", from: 0.5) }, containsSpeech: { _ in true }) { line in
            lines.withLock { $0.append(line) }
        }
        try await reader.read(file)
        let heard = lines.withLock { $0 }
        #expect(heard.count == 3)
        #expect(heard.map(\.start) == heard.map(\.start).sorted())
        #expect(heard.last!.start > 16)
    }

    @Test func aRereadThatFailsPartWaySaysSo() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "case-reread-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: file) }
        let speech = MeetingChunkerTests.quiet(0.5) + MeetingChunkerTests.tone(7) + MeetingChunkerTests.quiet(0.8)
        try Self.write(speech + speech, to: file)
        let reads = OSAllocatedUnfairLock(initialState: 0)
        let reader = MeetingReader(read: { _ in
            if reads.withLock({ $0 += 1; return $0 }) > 1 { throw CancellationError() }
            return Self.words("hello there.", from: 0.5)
        }, containsSpeech: { _ in true }) { _ in }
        try await reader.read(file)
        #expect(reader.isIncomplete)
    }

    @Test func silentChunksAreNotRead() async {
        let reads = OSAllocatedUnfairLock(initialState: 0)
        let reader = MeetingReader(read: { _ in
            reads.withLock { $0 += 1 }
            return []
        }, containsSpeech: { _ in nil }) { _ in }
        reader.take(MeetingChunkerTests.quiet(20))
        await reader.finish()
        #expect(reads.withLock { $0 } == 0)
    }
}

@Suite(.enabled(if: ProcessInfo.processInfo.environment["CASE_PARAKEET"] != nil), .serialized)
struct LiveMeetingReaderTests {
    @Test func aQuietMicrophoneIsStillHeard() async throws {
        try await Parakeet.install()
        let folder = URL(filePath: ProcessInfo.processInfo.environment["CASE_PARAKEET"]!)
        let clip = try #require(try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".caf") }.sorted().first)
        let file = try AVAudioFile(forReading: folder.appending(path: clip))
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
        try file.read(into: buffer)
        let samples = SpeechAudio.samples(buffer)
        var level = TrackLevel()
        for start in stride(from: 0, to: samples.count - TrackLevel.frame, by: TrackLevel.frame) { level.hear(samples[start..<start + TrackLevel.frame]) }
        let loud = try #require(level.loudDB)
        let scale = pow(10, (-57 - loud) / 20)
        let quiet = samples.map { $0 * scale }
        print(String(format: "QUIET clip %.1f s at %.0f dB, turned down to -57 dB", Double(samples.count) / 16_000, loud))
        func read(raising: Bool) async -> String {
            let lines = OSAllocatedUnfairLock<[String]>(initialState: [])
            let reader = MeetingReader(raisesQuiet: raising) { line in lines.withLock { $0.append(line.text) } }
            reader.take(quiet)
            await reader.finish()
            return lines.withLock { $0.joined(separator: " ") }
        }
        let asIs = await read(raising: false)
        let raised = await read(raising: true)
        print("QUIET AS IS   \(asIs)\nQUIET RAISED  \(raised)")
        for word in ["testing", "transcribed", "Apple", "transcript"] { #expect(raised.contains(word), "\(word)") }
        Parakeet.unload()
    }

    @Test func readsAMeetingTrackInPieces() async throws {
        try await Parakeet.install()
        let folder = URL(filePath: ProcessInfo.processInfo.environment["CASE_PARAKEET"]!)
        var track: [Float] = []
        for clip in try FileManager.default.contentsOfDirectory(atPath: folder.path).filter({ $0.hasSuffix(".caf") }).sorted() {
            let file = try AVAudioFile(forReading: folder.appending(path: clip))
            let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
            try file.read(into: buffer)
            track += SpeechAudio.samples(buffer) + [Float](repeating: 0, count: 16_000)
        }
        let lines = OSAllocatedUnfairLock<[MeetingReader.Line]>(initialState: [])
        let reader = MeetingReader(raisesQuiet: true) { line in lines.withLock { $0.append(line) } }
        let started = Date()
        for start in stride(from: 0, to: track.count, by: 1_600) {
            reader.take(Array(track[start..<min(start + 1_600, track.count)]))
        }
        await reader.finish()
        print(String(format: "TRACK %.0f s read in %.1f s", Double(track.count) / 16_000, Date().timeIntervalSince(started)))
        let heard = lines.withLock { $0 }
        for line in heard { print(String(format: "%6.1f–%6.1f  %@", line.start, line.end, line.text)) }
        #expect(!heard.isEmpty)
        #expect(zip(heard, heard.dropFirst()).allSatisfy { $0.start <= $1.start })

        let piece = Array(track.prefix(14 * 16_000))
        let timed = Date()
        _ = try await Parakeet.words(piece, bias: nil)
        print(String(format: "A 14 s piece read in %.0f ms", Date().timeIntervalSince(timed) * 1000))

        let file = FileManager.default.temporaryDirectory.appending(path: "case-reread-\(UUID().uuidString).caf")
        defer { try? FileManager.default.removeItem(at: file) }
        try MeetingReaderTests.write(track, to: file)
        let again = Date()
        let reread = try await MeetingReader.reread(file, raisesQuiet: true)
        print(String(format: "REREAD %.0f s read again in %.1f s, %d lines (live %d)", Double(track.count) / 16_000,
                     Date().timeIntervalSince(again), reread.count, heard.count))
        #expect(reader.isIncomplete, "141 s arriving at once is more than two minutes behind")
        #expect(reread.count > heard.count)
        #expect(Set(heard.map(\.text)).isSubset(of: Set(reread.map(\.text))))
        Parakeet.unload()
    }
}
