import Foundation

nonisolated struct PauseSegmenter: Sendable {
    private struct Thresholds: Sendable {
        var minimumPiece: Duration
        var pause: Duration
        var longPiece: Duration
        var longPiecePause: Duration
    }

    static var dictation: Self {
        Self(minimumPiece: .seconds(12), pause: .milliseconds(650), longPiece: .seconds(18), longPiecePause: .milliseconds(480))
    }

    static var meeting: Self {
        Self(minimumPiece: .seconds(3), pause: .milliseconds(600), longPiece: .seconds(8), longPiecePause: .milliseconds(480))
    }

    private let thresholds: Thresholds
    private var speech = SpeechFrames()
    private var frame: [Float] = []
    private var position = 0
    private var pieceStart = 0
    private var silentFrames = 0
    private var heardSpeech = false

    init(minimumPiece: Duration = .seconds(3), pause: Duration = .milliseconds(600),
         longPiece: Duration = .seconds(8), longPiecePause: Duration = .milliseconds(300)) {
        thresholds = Thresholds(minimumPiece: minimumPiece, pause: pause, longPiece: longPiece, longPiecePause: longPiecePause)
    }

    mutating func setPieceStart(_ start: Int) {
        pieceStart = min(start, position)
    }

    mutating func push<S: Collection<Float>>(_ samples: S) -> Int? {
        var cut: Int?
        var rest = samples[...]
        while !rest.isEmpty {
            let take = min(rest.count, SpeechFrames.frameSamples - frame.count)
            frame.append(contentsOf: rest.prefix(take))
            rest = rest.dropFirst(take)
            if frame.count == SpeechFrames.frameSamples {
                cut = completeFrame() ?? cut
                frame.removeAll(keepingCapacity: true)
            }
        }
        return cut
    }

    private mutating func completeFrame() -> Int? {
        position += SpeechFrames.frameSamples
        if speech.classify(frame[...]).speech {
            silentFrames = 0
            heardSpeech = true
            return nil
        }
        silentFrames += 1
        let piece = position - pieceStart
        let pause = piece >= Self.samples(thresholds.longPiece) ? thresholds.longPiecePause : thresholds.pause
        guard heardSpeech, piece >= Self.samples(thresholds.minimumPiece),
              silentFrames * SpeechFrames.frameSamples >= Self.samples(pause) else { return nil }
        let cut = position - silentFrames * SpeechFrames.frameSamples / 2
        pieceStart = cut
        silentFrames = 0
        heardSpeech = false
        return cut
    }

    private static func samples(_ duration: Duration) -> Int {
        Int(duration.seconds * 1_000) * SpeechFrames.sampleRate / 1_000
    }
}
