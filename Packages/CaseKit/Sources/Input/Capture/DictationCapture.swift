import Foundation

nonisolated struct DictationCapture: Sendable {
    static let preRoll = Duration.milliseconds(450)
    static let timelineBuffer = Duration.seconds(10)
    static let minimumHold = Duration.milliseconds(300)
    static let postReleaseTail = Duration.milliseconds(200)
    static let maxReleaseTail = Duration.milliseconds(600)
    static let tailDeliveryGrace = Duration.milliseconds(100)
    static let chunkGapTolerance = Duration.milliseconds(50)
    static let maxRecordingSamples = sampleRate * 60 * 30
    static let sampleRate = 16_000

    enum Finish {
        case discard
        case transcribe(Clip)
    }

    private var ring = SampleRing(capacity: samplesFor(timelineBuffer, rate: sampleRate))
    private var ringCapturedThrough: CaptureInstant?
    private(set) var recording: Recording?

    var isRecording: Bool { recording != nil }

    mutating func ingest(_ samples: [Float], capturedThrough: CaptureInstant) {
        recording?.push(samples, through: capturedThrough)
        ring.append(samples)
        ringCapturedThrough = capturedThrough
    }

    mutating func forgetTimeline() {
        ring.removeAll()
        ringCapturedThrough = nil
    }

    mutating func start(pressedAt occurredAt: CaptureInstant, preRoll: Duration = preRoll) {
        let delayedAudio = ringCapturedThrough.flatMap { $0.checkedDuration(since: occurredAt) } ?? .zero
        start(at: occurredAt, keeping: preRoll + delayedAudio)
        if let through = ringCapturedThrough, var recording {
            recording.recordedThrough = through
            recording.prePress = recording.prePress.saturatingSubtract(delayedAudio)
            self.recording = recording
        }
    }

    mutating func start(aheadOfAudioAt pressedAt: CaptureInstant, preRoll: Duration = preRoll) {
        guard let through = ringCapturedThrough else { return start(at: pressedAt, keeping: preRoll) }
        guard let ahead = pressedAt.checkedDuration(since: through) else { return start(pressedAt: pressedAt, preRoll: preRoll) }
        start(at: pressedAt, keeping: preRoll.saturatingSubtract(ahead))
        recording?.prePress += min(ahead, preRoll)
        recording?.skipSamples = samplesFor(ahead.saturatingSubtract(preRoll), rate: Self.sampleRate)
        recording?.recordedThrough = through
    }

    private mutating func start(at now: CaptureInstant, keeping duration: Duration) {
        let preRoll = min(samplesFor(duration, rate: Self.sampleRate), ring.count)
        var recording = Recording(startedAt: now)
        recording.prePress = durationFor(frames: preRoll, rate: Self.sampleRate)
        recording.append(ring.last(preRoll))
        recording.trackVoice()
        self.recording = recording
    }

    mutating func cancel() {
        recording = nil
    }

    func wouldTranscribe(endedAt: CaptureInstant) -> Bool {
        recording.map { endedAt.duration(since: $0.startedAt) >= Self.minimumHold } ?? false
    }

    mutating func finish(endedAt: CaptureInstant, tail: Duration = .zero) -> Finish {
        guard wouldTranscribe(endedAt: endedAt), var recording else {
            recording = nil
            return .discard
        }
        self.recording = nil
        let keptTail = recording.recordedThrough.flatMap { $0.checkedDuration(since: endedAt) }.map { min($0, tail) } ?? .zero
        let prePress = recording.prePress
        let samples = recording.finish(endedAt: endedAt + tail)
        return .transcribe(Clip(samples: samples,
                                tailSamples: min(samplesFor(keptTail, rate: Self.sampleRate), samples.count),
                                pressSamples: min(samplesFor(prePress, rate: Self.sampleRate), samples.count)))
    }
}

// MARK: - Recording

nonisolated extension DictationCapture {
    struct Recording: Sendable {
        let startedAt: CaptureInstant
        var samples: [Float] = []
        var acceptedSamples = 0
        var recordedThrough: CaptureInstant?
        var prePress = Duration.zero
        var skipSamples = 0
        var maxChunkGap = Duration.zero
        var limitReached = false
        var voice = VoiceTrack()

        init(startedAt: CaptureInstant) {
            self.startedAt = startedAt
            samples.reserveCapacity(DictationCapture.sampleRate * 10)
        }

        @discardableResult
        mutating func append<S: Collection<Float>>(_ new: S) -> Int {
            let accepted = min(new.count, max(0, DictationCapture.maxRecordingSamples - acceptedSamples))
            samples.append(contentsOf: new.prefix(accepted))
            acceptedSamples += accepted
            if acceptedSamples >= DictationCapture.maxRecordingSamples { limitReached = true }
            return accepted
        }

        mutating func push(_ new: [Float], through capturedThrough: CaptureInstant) {
            guard !limitReached else { return }
            if let previous = recordedThrough {
                let capturedFrom = capturedThrough.subtracting(frames: new.count, rate: DictationCapture.sampleRate)
                maxChunkGap = max(maxChunkGap, capturedFrom.duration(since: previous))
            }
            let skip = min(skipSamples, new.count)
            skipSamples -= skip
            let candidate = new.dropFirst(skip)
            let accepted = append(candidate)
            trackVoice()
            recordedThrough = capturedThrough.subtracting(frames: candidate.count - accepted, rate: DictationCapture.sampleRate)
        }

        mutating func trackVoice() {
            voice.extend(samples[min(voice.consumed, samples.count)...])
        }

        func frame(at instant: CaptureInstant) -> Int {
            samplesFor(prePress + instant.duration(since: startedAt), rate: DictationCapture.sampleRate) / VoiceTrack.frame
        }

        func after(_ endedAt: CaptureInstant, frame: Int) -> Duration {
            let offset = Duration.seconds(Double(frame * VoiceTrack.frame) / Double(DictationCapture.sampleRate))
            return offset.saturatingSubtract(prePress + endedAt.duration(since: startedAt))
        }

        func finish(endedAt: CaptureInstant) -> [Float] {
            var kept = acceptedSamples
            if let recordedThrough, let postRelease = recordedThrough.checkedDuration(since: endedAt) {
                kept = max(0, kept - samplesFor(postRelease, rate: DictationCapture.sampleRate))
            }
            return Array(samples.prefix(min(kept, DictationCapture.maxRecordingSamples)))
        }
    }
}

// MARK: - Clip

nonisolated extension DictationCapture {
    struct Clip: Sendable {
        static let silenceThreshold: Float = -50
        static let relativeMargin: Float = 12
        static let relativeFloor: Float = -66
        static let sustained = Duration.milliseconds(180)
        static let window = 480
        static let levelFloor: Float = -120

        var samples: [Float]
        var tailSamples = 0
        var pressSamples = 0

        var durationMilliseconds: Int { samples.count * 1_000 / DictationCapture.sampleRate }

        var released: ArraySlice<Float> { samples.prefix(max(0, samples.count - tailSamples)) }

        func isNearSilent(detector: (ArraySlice<Float>) -> Bool?) -> Bool {
            let gate = LevelGate(measuring: released)
            guard gate.passes else { return true }
            switch detector(released) {
            case false?: return true
            case true?: return false
            case nil: return !gate.reachesFixedThreshold
            }
        }
    }

    struct LevelGate {
        let loudest: Float
        let noiseFloor: Float?
        let relativeThreshold: Float?
        let sustainedRunWindows: Int

        static var sustainedWindowsNeeded: Int {
            let windowMilliseconds = Clip.window * 1_000 / DictationCapture.sampleRate
            return (Int(Clip.sustained.seconds * 1_000) + windowMilliseconds - 1) / windowMilliseconds
        }

        init(measuring samples: ArraySlice<Float>) {
            let levels = Self.windowLevels(samples)
            loudest = levels.reduce(Clip.levelFloor, max)
            noiseFloor = Self.noiseFloor(levels)
            relativeThreshold = noiseFloor.map { max($0 + Clip.relativeMargin, Clip.relativeFloor) }
            sustainedRunWindows = relativeThreshold.map { Self.longestRun(levels, threshold: $0) } ?? 0
        }

        var reachesFixedThreshold: Bool { loudest >= Clip.silenceThreshold }
        var passes: Bool { reachesFixedThreshold || sustainedRunWindows >= Self.sustainedWindowsNeeded }

        static func longestRun(_ levels: [Float], threshold: Float) -> Int {
            var run = 0, longest = 0, bridged = false
            for level in levels {
                if level >= threshold {
                    run += 1
                    longest = max(longest, run)
                    bridged = false
                } else if run == 0 {
                    bridged = false
                } else if bridged {
                    run = 0
                    bridged = false
                } else {
                    bridged = true
                }
            }
            return longest
        }

        static func noiseFloor(_ levels: [Float]) -> Float? {
            let audible = levels.filter { $0 > Clip.levelFloor }.sorted()
            return audible.isEmpty ? nil : audible[(audible.count - 1) / 10]
        }

        static func windowLevels(_ samples: ArraySlice<Float>) -> [Float] {
            stride(from: samples.startIndex, to: samples.endIndex, by: Clip.window).map { start in
                let window = samples[start..<min(start + Clip.window, samples.endIndex)]
                let count = Double(window.count)
                let mean = window.reduce(0.0) { $0 + Double($1) } / count
                let variance = window.reduce(0.0) { $0 + (Double($1) - mean) * (Double($1) - mean) } / count
                return max(Float(20 * log10(max(variance.squareRoot(), 1e-6))), Clip.levelFloor)
            }
        }
    }
}

// MARK: - Ring

nonisolated struct SampleRing: Sendable {
    private var storage: [Float]
    private var start = 0
    private(set) var count = 0

    init(capacity: Int) {
        storage = [Float](repeating: 0, count: capacity)
    }

    mutating func append(_ samples: [Float]) {
        let capacity = storage.count
        for sample in samples.suffix(capacity) {
            storage[(start + count) % capacity] = sample
            if count < capacity { count += 1 } else { start = (start + 1) % capacity }
        }
    }

    mutating func removeAll() {
        start = 0
        count = 0
    }

    func last(_ n: Int) -> [Float] {
        let n = min(n, count), capacity = storage.count
        return (count - n..<count).map { storage[(start + $0) % capacity] }
    }
}
