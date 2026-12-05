import Foundation

nonisolated struct MeetingChunk: Equatable {
    var start: Int
    var overlap: Int
    var tail: Int
    var samples: [Float]

    var isSilent: Bool { MeetingChunker.silent(samples) }
}

nonisolated struct MeetingChunker {
    static let rate = 16_000
    static let frame = rate / 50
    static let minimum = rate * 3
    static let target = rate * 6
    static let maximum = rate * 14
    static let overlapLength = rate * 2
    static let minimumTail = rate * 3 / 10
    static let valleyFrames = 8
    static let valleyDrop: Float = 10
    static let silentDB: Float = -60

    private var buffer: [Float] = []
    private var bufferStart = 0
    private var chunkStart = 0
    private var overlap = 0
    private var segmenter = PauseSegmenter.meeting
    private var pauses: [Int] = []
    private let raises: Bool
    private var level = TrackLevel()

    init(raisesQuiet: Bool = false) {
        raises = raisesQuiet
    }

    mutating func push(_ samples: some Collection<Float>) -> [MeetingChunk] {
        var chunks: [MeetingChunk] = []
        let samples = Array(samples)
        var offset = 0
        while offset < samples.count {
            let frame = samples[offset..<min(offset + Self.frame, samples.count)]
            offset += frame.count
            if raises { level.hear(frame) }
            buffer.append(contentsOf: frame)
            if let cut = segmenter.push(frame) { pauses.append(cut) }
            while let chunk = nextChunk() { chunks.append(chunk) }
            segmenter.setPieceStart(chunkStart)
        }
        return chunks
    }

    mutating func finish() -> MeetingChunk? {
        defer {
            let level = level
            self = MeetingChunker(raisesQuiet: raises)
            self.level = level
        }
        guard end >= chunkStart + max(Self.minimumTail, 1) else { return nil }
        return chunk(from: chunkStart - overlap, to: end, tail: 0)
    }

    private var end: Int { bufferStart + buffer.count }

    private func chunk(from begin: Int, to cut: Int, tail: Int) -> MeetingChunk {
        var samples = Array(buffer[(begin - bufferStart)..<(cut - bufferStart)])
        if raises, !Self.silent(samples) { TrackLevel.raise(&samples, by: level.gain) }
        return MeetingChunk(start: begin, overlap: overlap, tail: tail, samples: samples)
    }

    private mutating func nextChunk() -> MeetingChunk? {
        let start = chunkStart
        let end = end
        pauses.removeAll { $0 < start + Self.minimum }
        let limit = start + Self.maximum
        let cut: Int
        let nextOverlap: Int
        if let preferred = pauses.first(where: { $0 >= start + Self.target && $0 <= min(limit, end) }) {
            (cut, nextOverlap) = (preferred, 0)
        } else if end >= limit {
            if let quiet = quietCut(start: start, limit: limit) ?? pauses.last(where: { $0 <= limit }) {
                (cut, nextOverlap) = (quiet, 0)
            } else {
                (cut, nextOverlap) = (limit, Self.overlapLength)
            }
        } else {
            return nil
        }
        let made = chunk(from: start - overlap, to: cut, tail: nextOverlap)
        let keepFrom = cut - nextOverlap
        buffer.removeFirst(keepFrom - bufferStart)
        bufferStart = keepFrom
        chunkStart = cut
        overlap = nextOverlap
        segmenter.setPieceStart(chunkStart)
        return made
    }

    private func quietCut(start: Int, limit: Int) -> Int? {
        let slice = buffer[(start - bufferStart)..<(limit - bufferStart)]
        let dbs = stride(from: slice.startIndex, to: slice.endIndex - Self.frame + 1, by: Self.frame).map {
            Self.frameDB(slice[$0..<$0 + Self.frame])
        }
        guard dbs.count >= Self.maximum / Self.frame else { return nil }
        let speech = dbs.sorted()[dbs.count * 4 / 5]
        guard speech > -55 else { return nil }
        let ceiling = speech - Self.valleyDrop
        var best: (score: (Int, Int), cut: Int)?
        var index = Self.target / Self.frame
        while index < dbs.count {
            guard dbs[index] <= ceiling else {
                index += 1
                continue
            }
            let runStart = index
            while index < dbs.count, dbs[index] <= ceiling { index += 1 }
            let runLength = index - runStart
            guard runLength >= Self.valleyFrames else { continue }
            let middle = runStart + runLength / 2
            let windowStart = min(max(middle - Self.valleyFrames / 2, runStart), index - Self.valleyFrames)
            let mean = dbs[windowStart..<windowStart + Self.valleyFrames].map { max($0, -80) }.reduce(0, +) / Float(Self.valleyFrames)
            let score = (Int((mean * 10).rounded()), -runLength)
            if best == nil || score < best!.score { best = (score, start + middle * Self.frame) }
        }
        return best?.cut
    }

    static func frameDB(_ frame: ArraySlice<Float>) -> Float {
        let count = Float(frame.count)
        let mean = frame.reduce(0, +) / count
        var energy = frame.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / count
        if !energy.isFinite { energy = 1 }
        return 10 * log10(max(energy, 1e-18))
    }

    static func silent(_ samples: [Float]) -> Bool {
        let threshold = pow(10, silentDB / 10)
        return stride(from: 0, to: samples.count, by: frame).allSatisfy { start in
            let frame = samples[start..<min(start + Self.frame, samples.count)]
            return frame.reduce(0) { $0 + $1 * $1 } / Float(frame.count) < threshold
        }
    }
}
