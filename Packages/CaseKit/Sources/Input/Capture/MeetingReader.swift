@preconcurrency import AVFoundation
import Foundation
import os

public nonisolated final class MeetingReader: Sendable {
    public struct Line: Sendable, Equatable {
        public var start: Double
        public var end: Double
        public var text: String
    }

    typealias Word = Parakeet.TimedWord
    typealias Read = @Sendable ([Float]) async throws -> [Word]

    static let sentencePause = 0.6
    static let seamAnchor = 0.3
    static let seamMaxWords = 12
    static let maxBacklog = MeetingChunker.rate * 120
    static let log = Logger(subsystem: "com.manav.case", category: "meetings")

    private struct State {
        var chunker: MeetingChunker
        var words: [Word] = []
        var lastPublishedStart = 0.0
        var pending: [MeetingChunk] = []
        var pendingSamples = 0
        var worker: Task<Void, Never>?
        var incomplete = false
    }

    private let state: OSAllocatedUnfairLock<State>
    private let read: Read
    private let containsSpeech: @Sendable (ArraySlice<Float>) -> Bool?
    private let onLine: @Sendable (Line) -> Void
    private let maxBacklog: Int?

    public convenience init(raisesQuiet: Bool, onLine: @escaping @Sendable (Line) -> Void) {
        self.init(raisesQuiet: raisesQuiet, maxBacklog: Self.maxBacklog, read: { try await Parakeet.words($0, bias: SpeechVocabulary.meeting) },
                  containsSpeech: SpeechDetector.containsSpeech, onLine: onLine)
    }

    init(raisesQuiet: Bool = false, maxBacklog: Int? = nil, read: @escaping Read,
         containsSpeech: @escaping @Sendable (ArraySlice<Float>) -> Bool?, onLine: @escaping @Sendable (Line) -> Void) {
        state = OSAllocatedUnfairLock(initialState: State(chunker: MeetingChunker(raisesQuiet: raisesQuiet)))
        self.maxBacklog = maxBacklog
        self.read = read
        self.containsSpeech = containsSpeech
        self.onLine = onLine
    }

    public static var isAvailable: Bool { Parakeet.isInstalled }

    public var isIncomplete: Bool { state.withLock { $0.incomplete } }

    var backlog: Int { state.withLock { $0.pendingSamples } }

    public func take(_ samples: [Float]) {
        state.withLock { state in
            for chunk in state.chunker.push(samples) { queue(chunk, &state) }
        }
    }

    public func finish() async {
        state.withLock { state in
            if let chunk = state.chunker.finish() { queue(chunk, &state) }
        }
        await caughtUp()
        let rest = state.withLock { state -> [Line] in
            let lines = Self.lines(state.words, after: &state.lastPublishedStart)
            state.words = []
            return lines
        }
        rest.forEach(onLine)
    }

    func caughtUp() async {
        while let worker = state.withLock({ $0.worker }) { await worker.value }
    }

    public static func reread(_ file: URL, raisesQuiet: Bool) async throws -> [Line] {
        let heard = OSAllocatedUnfairLock<[Line]>(initialState: [])
        let reader = MeetingReader(raisesQuiet: raisesQuiet, maxBacklog: nil, read: { try await Parakeet.words($0, bias: SpeechVocabulary.meeting) },
                                   containsSpeech: SpeechDetector.containsSpeech) { line in heard.withLock { $0.append(line) } }
        try await reader.read(file)
        guard !reader.isIncomplete else { throw CancellationError() }
        return heard.withLock { $0 }
    }

    func read(_ file: URL) async throws {
        let input = try AVAudioFile(forReading: file, commonFormat: .pcmFormatFloat32, interleaved: false)
        guard input.processingFormat.sampleRate == SpeechAudio.sampleRate, input.processingFormat.channelCount == 1 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let block = AVAudioFrameCount(SpeechAudio.sampleRate)
        while input.framePosition < input.length {
            guard let buffer = AVAudioPCMBuffer(pcmFormat: input.processingFormat, frameCapacity: block) else { break }
            try input.read(into: buffer, frameCount: block)
            if buffer.frameLength == 0 { break }
            take(SpeechAudio.samples(buffer))
            if backlog > MeetingChunker.maximum { await caughtUp() }
        }
        await finish()
    }

    private func queue(_ chunk: MeetingChunk, _ state: inout State) {
        state.pending.append(chunk)
        state.pendingSamples += chunk.samples.count
        if let maxBacklog, state.pendingSamples > maxBacklog {
            if !state.incomplete { Self.log.warning("Meeting reading fell behind; skipping the oldest audio to read again after the meeting") }
            state.incomplete = true
            while state.pendingSamples > maxBacklog / 2, !state.pending.isEmpty {
                state.pendingSamples -= state.pending.removeFirst().samples.count
            }
        }
        if state.worker == nil {
            state.worker = Task.detached(priority: .utility) { [self] in await work() }
        }
    }

    private func work() async {
        while let chunk = state.withLock({ state -> MeetingChunk? in
            if state.pending.isEmpty {
                state.worker = nil
                return nil
            }
            return state.pending.removeFirst()
        }) {
            await readChunk(chunk)
            state.withLock { $0.pendingSamples -= chunk.samples.count }
        }
    }

    private func readChunk(_ chunk: MeetingChunk) async {
        var words: [Word] = []
        if !chunk.isSilent, containsSpeech(chunk.samples[...]) != false {
            do {
                words = try await read(chunk.samples)
            } catch {
                state.withLock { $0.incomplete = true }
                Self.log.error("A piece of the meeting couldn't be read: \(error.localizedDescription, privacy: .public)")
            }
        }
        let heard = words
        let lines = state.withLock { state in
            state.words = Self.accept(heard, of: chunk, after: state.words)
            let published = Self.settled(state.words, chunk: chunk)
            let ready = Array(state.words[..<published])
            state.words.removeFirst(published)
            return Self.lines(ready, after: &state.lastPublishedStart)
        }
        lines.forEach(onLine)
    }

    static func settled(_ words: [Word], chunk: MeetingChunk) -> Int {
        let groups = sentenceGroups(words)
        guard chunk.tail > 0 else { return words.count }
        let rate = Double(MeetingChunker.rate)
        let seam = Double(chunk.start + chunk.samples.count) / rate - Double(chunk.tail) / rate / 2
        var count = 0
        for (index, group) in groups.enumerated() {
            let closed = words[group.upperBound - 1].text.hasSuffix(anyOf: ".?!。？！")
                || (index + 1 < groups.count && words[groups[index + 1].lowerBound].start < seam)
            guard words[group].allSatisfy({ $0.start < seam }), closed else { break }
            count = group.upperBound
        }
        return count
    }

    static func accept(_ words: [Word], of chunk: MeetingChunk, after previous: [Word]) -> [Word] {
        let rate = Double(MeetingChunker.rate)
        let chunkStart = Double(chunk.start) / rate
        let duration = Double(chunk.samples.count) / rate
        var incoming = words.compactMap { word -> Word? in
            let text = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            let start = min(max(word.start, 0), duration)
            let end = min(max(word.end, start), duration)
            return Word(text: text, start: chunkStart + start, end: chunkStart + end)
        }.sorted { $0.start < $1.start }
        var kept = previous
        if chunk.overlap > 0, !incoming.isEmpty {
            let overlap = Double(chunk.overlap) / rate
            if let (keep, skip) = seamAnchor(previous: kept, incoming: incoming, overlapStart: chunkStart, overlap: overlap) {
                kept = Array(kept.prefix(keep))
                incoming.removeFirst(skip)
            } else {
                let seam = chunkStart + overlap / 2
                kept.removeAll { $0.start >= seam }
                incoming.removeAll { $0.start < seam }
                let repeated = repeatedPrefix(kept.map { normalize($0.text) }, incoming.map { normalize($0.text) })
                incoming.removeFirst(repeated)
            }
        }
        var floor = kept.last?.start ?? 0
        for index in incoming.indices {
            incoming[index].start = max(incoming[index].start, floor)
            incoming[index].end = max(incoming[index].end, incoming[index].start)
            floor = incoming[index].start
        }
        return kept + incoming
    }

    static func seamAnchor(previous: [Word], incoming: [Word], overlapStart: Double, overlap: Double) -> (Int, Int)? {
        let end = overlapStart + overlap
        let middle = overlapStart + overlap / 2
        let inOverlap = { (word: Word) in word.start >= overlapStart && word.start < end }
        var best: (distance: Double, keep: Int, skip: Int)?
        for (keep, old) in previous.enumerated() where inOverlap(old) {
            let oldText = normalize(old.text)
            guard !oldText.isEmpty else { continue }
            for (skip, new) in incoming.enumerated() where inOverlap(new) {
                if abs(old.start - new.start) <= seamAnchor, normalize(new.text) == oldText {
                    let distance = abs(old.start - middle)
                    if best == nil || distance < best!.distance { best = (distance, keep + 1, skip + 1) }
                }
            }
        }
        return best.map { ($0.keep, $0.skip) }
    }

    static func repeatedPrefix(_ previous: [String], _ next: [String]) -> Int {
        let longest = min(previous.count, next.count, seamMaxWords)
        guard longest >= 2 else { return 0 }
        return (2...longest).reversed().first { Array(previous.suffix($0)) == Array(next.prefix($0)) } ?? 0
    }

    static func normalize(_ word: String) -> String {
        String(word.filter { $0.isLetter || $0.isNumber }).lowercased()
    }

    static func sentenceGroups(_ words: [Word]) -> [Range<Int>] {
        var groups: [Range<Int>] = []
        var groupEnd = 0.0
        for (index, word) in words.enumerated() {
            if let last = groups.last, !words[last.upperBound - 1].text.hasSuffix(anyOf: ".?!。？！"),
               word.start - groupEnd < sentencePause {
                groups[groups.count - 1] = last.lowerBound..<(index + 1)
                groupEnd = max(groupEnd, word.end)
            } else {
                groupEnd = word.end
                groups.append(index..<(index + 1))
            }
        }
        return groups
    }

    static func lines(_ words: [Word], after floor: inout Double) -> [Line] {
        sentenceGroups(words).map { group in
            let start = max(words[group.lowerBound].start, floor)
            floor = start
            let end = max(words[group].map(\.end).max() ?? start, start)
            return Line(start: start, end: end, text: words[group].map(\.text).joined(separator: " "))
        }
    }
}

private extension String {
    nonisolated func hasSuffix(anyOf characters: String) -> Bool {
        last.map { characters.contains($0) } ?? false
    }
}
