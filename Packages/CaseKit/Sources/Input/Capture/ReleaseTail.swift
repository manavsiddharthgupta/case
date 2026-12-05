import Foundation

nonisolated enum ReleaseTail: Equatable, Sendable {
    case waiting(growing: Bool)
    case through(Duration)

    var bound: Duration {
        switch self {
        case .waiting(growing: true): DictationCapture.maxReleaseTail
        case .waiting(growing: false): DictationCapture.postReleaseTail
        case .through(let tail): tail
        }
    }
}

nonisolated extension DictationCapture {
    static let minReleaseTail = Duration.milliseconds(40)
    static let quietBeforeRelease = 3
    static let tailSpeechFrames = 5
    static let tailQuietFrames = 8
    static let tailSpeechGapFrames = 2
    static let stopToneMargin = Duration.milliseconds(60)

    func releaseTail(endedAt: CaptureInstant, tone: Duration = .zero) -> ReleaseTail {
        guard let recording else { return .through(Self.postReleaseTail) }
        if recording.limitReached { return .through(.zero) }
        let through = recording.recordedThrough ?? endedAt
        if let tail = recording.quietReleaseTail(endedAt: endedAt, through: through) { return .through(tail) }
        if through < endedAt + Self.postReleaseTail { return .waiting(growing: false) }

        let voice = recording.voice
        let heard = voice.frames
        let capped = through >= endedAt + Self.maxReleaseTail
        let base = min(recording.frame(at: endedAt + Self.postReleaseTail), heard)
        if !voice.talking(until: base, from: 0) { return .through(Self.postReleaseTail) }
        let afterTone = tone == .zero ? 0 : recording.frame(at: endedAt + tone + Self.stopToneMargin)
        let decision = max(base, afterTone + Self.tailSpeechFrames)
        if decision > recording.frame(at: endedAt + Self.maxReleaseTail) { return .through(Self.postReleaseTail) }
        if heard < decision { return capped ? .through(Self.postReleaseTail) : .waiting(growing: true) }
        if !voice.talking(until: decision, from: afterTone) { return .through(Self.postReleaseTail) }

        let tail = { (frame: Int) in min(max(recording.after(endedAt, frame: frame), Self.postReleaseTail), Self.maxReleaseTail) }
        if let end = voice.quietEnd(from: decision, to: heard) { return .through(tail(end)) }
        return capped ? .through(Self.maxReleaseTail) : .waiting(growing: true)
    }
}

nonisolated extension DictationCapture.Recording {
    func quietReleaseTail(endedAt: CaptureInstant, through: CaptureInstant) -> Duration? {
        guard voice.heardSpeech, maxChunkGap <= DictationCapture.chunkGapTolerance else { return nil }
        let release = frame(at: endedAt)
        let quiet = (voice.first..<max(voice.first, release)).reversed().prefix(10).prefix { voice.isQuiet($0) }.count
        guard quiet >= DictationCapture.quietBeforeRelease else { return nil }
        let silence = Duration.seconds(Double(quiet * VoiceTrack.frame) / Double(DictationCapture.sampleRate))
        let tail = max(DictationCapture.postReleaseTail.saturatingSubtract(silence), DictationCapture.minReleaseTail)
        guard through >= endedAt + tail else { return nil }
        let end = frame(at: endedAt + tail) + 1
        guard end <= voice.frames, (release..<end).allSatisfy({ voice.isQuiet($0) }) else { return nil }
        return tail
    }
}

nonisolated struct VoiceTrack: Sendable {
    static let frame = SpeechFrames.frameSamples
    static let history = 150

    private var speech = SpeechFrames()
    private var pending: [Float] = []
    private(set) var consumed = 0
    private(set) var heardSpeech = false
    private var flags: [FrameLevel] = []
    private(set) var first = 0

    mutating func extend(_ samples: ArraySlice<Float>) {
        consumed += samples.count
        var rest = samples
        while !rest.isEmpty {
            let take = min(rest.count, Self.frame - pending.count)
            pending.append(contentsOf: rest.prefix(take))
            rest = rest.dropFirst(take)
            guard pending.count == Self.frame else { continue }
            var level = speech.classify(pending[...])
            level.quiet = level.quiet && pending.allSatisfy(\.isFinite)
            heardSpeech = heardSpeech || level.speech
            flags.append(level)
            pending.removeAll(keepingCapacity: true)
            if flags.count > Self.history {
                flags.removeFirst()
                first += 1
            }
        }
    }

    var frames: Int { first + flags.count }

    func isSpeech(_ frame: Int) -> Bool {
        level(frame)?.speech ?? false
    }

    func isQuiet(_ frame: Int) -> Bool {
        level(frame)?.quiet ?? false
    }

    private func level(_ frame: Int) -> FrameLevel? {
        let index = frame - first
        return flags.indices.contains(index) ? flags[index] : nil
    }

    func talking(until end: Int, from: Int) -> Bool {
        var speech = 0, gap = 0, frame = end
        while frame > max(from, first) {
            frame -= 1
            if isSpeech(frame) {
                speech += 1
                gap = 0
                if speech >= DictationCapture.tailSpeechFrames { return true }
            } else {
                gap += 1
                if gap > DictationCapture.tailSpeechGapFrames { return false }
            }
        }
        return false
    }

    func quietEnd(from: Int, to end: Int) -> Int? {
        var quiet = 0
        for frame in from..<max(from, end) {
            if isSpeech(frame) {
                quiet = 0
            } else {
                quiet += 1
                if quiet == DictationCapture.tailQuietFrames { return frame + 1 }
            }
        }
        return nil
    }
}
