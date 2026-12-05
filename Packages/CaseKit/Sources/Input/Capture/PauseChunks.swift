import Foundation
import os

nonisolated final class PauseChunks: Sendable {
    static let maxInFlight = 2
    static let leadIn = 1_600
    static let quietTail = 1_280

    typealias Read = @Sendable ([Float]) async throws -> String

    private struct State {
        var segmenter = PauseSegmenter.dictation
        var unsealed: [Float] = []
        var sealedEnd = 0
        var submitted = 0
        var inFlight = 0
        var texts: [String] = []
        var covered = 0
        var failed = false
        var cancelled = false
        var reading: Task<Void, Never>?
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    private let read: Read
    private let containsSpeech: @Sendable (ArraySlice<Float>) -> Bool?

    init(read: @escaping Read, containsSpeech: @escaping @Sendable (ArraySlice<Float>) -> Bool? = { _ in nil }) {
        self.read = read
        self.containsSpeech = containsSpeech
    }

    func observe(_ fresh: ArraySlice<Float>) {
        state.withLock { state in
            guard !state.cancelled else { return }
            var rest = fresh
            while !rest.isEmpty {
                let block = rest.prefix(SpeechFrames.frameSamples)
                rest = rest.dropFirst(block.count)
                state.unsealed.append(contentsOf: block)
                guard let cut = state.segmenter.push(block), cut > state.sealedEnd else { continue }
                guard state.inFlight < Self.maxInFlight else {
                    state.segmenter.setPieceStart(state.sealedEnd)
                    continue
                }
                let piece = Array(state.unsealed.prefix(cut - state.sealedEnd))
                state.unsealed.removeFirst(piece.count)
                state.sealedEnd = cut
                state.submitted += 1
                state.inFlight += 1
                let previous = state.reading
                state.reading = Task.detached(priority: .userInitiated) { [self] in
                    await previous?.value
                    await readPiece(piece)
                }
            }
        }
    }

    private func readPiece(_ piece: [Float]) async {
        defer { state.withLock { $0.inFlight -= 1 } }
        guard state.withLock({ !$0.cancelled && !$0.failed }) else { return }
        guard containsSpeech(piece[...]) != false else {
            state.withLock { $0.covered += piece.count }
            return
        }
        do {
            let text = try await read(Self.trimLeadingSilence(Self.trimTrailingSilence(piece)))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            state.withLock { state in
                if !text.isEmpty { state.texts.append(text) }
                state.covered += piece.count
            }
        } catch {
            state.withLock { $0.failed = true }
        }
    }

    func cancel() {
        state.withLock { $0.cancelled = true }
    }

    func finish(clipLength: Int) async -> (texts: [String], sealedEnd: Int)? {
        let reading = state.withLock { state -> Task<Void, Never>?? in
            state.submitted == 0 ? nil : .some(state.reading)
        }
        guard let reading else { return nil }
        await reading?.value
        return state.withLock { state in
            guard !state.cancelled, !state.failed, state.sealedEnd <= clipLength, state.covered == state.sealedEnd else {
                return nil
            }
            return (state.texts, state.sealedEnd)
        }
    }

    var submitted: Int { state.withLock(\.submitted) }

    static func trimLeadingSilence(_ samples: [Float]) -> [Float] {
        var frames = SpeechFrames()
        let wholeFrames = samples.count / SpeechFrames.frameSamples
        for index in 0..<wholeFrames {
            let start = index * SpeechFrames.frameSamples
            if !frames.classify(samples[start..<start + SpeechFrames.frameSamples]).quiet {
                return Array(samples.dropFirst(max(0, start - leadIn)))
            }
        }
        return samples
    }

    static func trimTrailingSilence(_ samples: [Float]) -> [Float] {
        let frames = (0..<samples.count / SpeechFrames.frameSamples).map {
            samples[$0 * SpeechFrames.frameSamples..<($0 + 1) * SpeechFrames.frameSamples]
        }
        let levels = frames.map(SpeechFrames.level)
        guard let floor = levels.min(),
              let last = levels.lastIndex(where: { !SpeechFrames.quiet(at: $0, floor: floor) }) else { return samples }
        return Array(samples.prefix((last + 1) * SpeechFrames.frameSamples + quietTail))
    }
}
