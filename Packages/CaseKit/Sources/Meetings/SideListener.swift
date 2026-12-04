@preconcurrency import AVFoundation
import Input
import os
import Speech

/// Apple's speech model for meetings, ready to use: the language and the audio format it wants.
public struct MeetingSpeech: Sendable {
    public enum Failure: LocalizedError {
        case unsupported

        public var errorDescription: String? { "Speech recognition isn't available for this language." }
    }

    let locale: Locale
    let format: AVAudioFormat

    /// The Mac's language if speech recognition has it, else US English. The model downloads once, if needed.
    public static func prepare() async throws -> MeetingSpeech {
        var locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current)
        if locale == nil { locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US")) }
        guard let locale else { throw Failure.unsupported }
        let transcriber = transcriber(locale)
        if let download = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await download.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw Failure.unsupported }
        return MeetingSpeech(locale: locale, format: format)
    }

    /// Finished lines only, each with the stretch of audio it came from.
    static func transcriber(_ locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
    }
}

/// Where each buffer goes on the meeting's clock. Sound is counted out by its samples, which keeps the two sides
/// in step; when one arrives later than the count says, as after a dropped stretch, the gap is filled with silence
/// so what follows still lines up.
struct RunClock {
    let sampleRate: Double
    /// Seconds into the meeting when this stretch's first sample was heard.
    private(set) var start: Double?
    private(set) var frames: Int64 = 0
    /// A gap shorter than this is jitter, not lost sound.
    static let tolerance: Double = 0.25

    /// The silence to put in before a buffer heard at `heard` seconds into the meeting, in frames.
    mutating func silenceBefore(heardAt heard: Double) -> Int64 {
        guard let start else {
            self.start = max(0, heard)
            return 0
        }
        let expected = start + Double(frames) / sampleRate
        let gap = heard - expected
        return gap > Self.tolerance ? Int64(gap * sampleRate) : 0
    }

    mutating func advance(_ count: Int64) {
        frames += count
    }

    /// The meeting clock at a moment of this stretch's audio.
    func meetingTime(_ secondsIntoRun: Double) -> Double {
        (start ?? 0) + secondsIntoRun
    }
}

/// One side of a meeting, for one stretch between pauses: its sound goes to speech recognition on the Mac, and each
/// finished line comes back placed on the meeting's clock. The sound is also written to a file in the meeting's
/// folder, so speakers can be told apart afterwards; it's deleted once they have been.
public nonisolated final class SideListener: @unchecked Sendable {
    static let log = Logger(subsystem: "com.manav.case", category: "meetings")

    public let side: TranscriptLine.Side
    private let meetingStart: Double
    private let converter: AudioConverter
    private let feed: AsyncStream<AnalyzerInput>.Continuation
    private let analyzer: SpeechAnalyzer
    private let results: Task<Void, Never>
    private let lock = OSAllocatedUnfairLock<State>(initialState: State())
    /// Whether anything but exact silence has come through. A call's sound with System Audio Recording off is
    /// nothing but zeros.
    public var hasHeardSound: Bool { lock.withLock { $0.heardSound } }

    /// How loud this side is right now, 0 to 1; nothing once its sound stops coming.
    public var level: Double {
        lock.withLock { Date.now.timeIntervalSince($0.levelAt) < 0.5 ? $0.level : 0 }
    }

    private struct State {
        var clock: RunClock?
        var file: AVAudioFile?
        var fileURL: URL?
        var heardSound = false
        /// How loud the last buffer was, 0 to 1, and when it was heard.
        var level = 0.0
        var levelAt = Date.distantPast
    }

    /// `meetingStart` is when the meeting began, in seconds on the host clock.
    public init(side: TranscriptLine.Side, speech: MeetingSpeech, meetingStart: Double, audioFolder: URL,
                onLine: @escaping @Sendable (TranscriptLine) -> Void) async throws {
        self.side = side
        self.meetingStart = meetingStart
        converter = AudioConverter(to: speech.format)
        let (audio, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
        self.feed = feed
        let transcriber = MeetingSpeech.transcriber(speech.locale)
        analyzer = SpeechAnalyzer(modules: [transcriber])
        let lock = lock
        results = Task {
            do {
                for try await result in transcriber.results where result.isFinal {
                    let text = String(result.text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !text.isEmpty else { continue }
                    let clock = lock.withLock { $0.clock }
                    let range = result.range
                    let start = clock?.meetingTime(range.start.seconds) ?? range.start.seconds
                    let end = clock?.meetingTime(range.end.seconds) ?? range.end.seconds
                    onLine(TranscriptLine(side: side, start: start, end: max(start, end), text: text))
                }
            } catch {
                Self.log.error("A meeting's speech couldn't be read: \(error.localizedDescription, privacy: .public)")
            }
        }
        try await analyzer.start(inputSequence: audio)
        lock.withLock { $0.fileURL = audioFolder }
    }

    /// One buffer of this side's sound, heard at `heard` seconds on the host clock.
    public func take(_ buffer: AVAudioPCMBuffer, heard: Double?) {
        guard let converted = converter.convert(buffer) else { return }
        let format = converter.format
        let at = (heard ?? hostSeconds()) - meetingStart
        let silence: Int64 = lock.withLock { state in
            if state.clock == nil { state.clock = RunClock(sampleRate: format.sampleRate) }
            let silence = state.clock!.silenceBefore(heardAt: at)
            if state.file == nil, let folder = state.fileURL, let start = state.clock?.start {
                let url = folder.appending(path: "\(side.rawValue)-\(Int(start * 1000)).caf")
                state.file = try? AVAudioFile(forWriting: url, settings: format.settings, commonFormat: format.commonFormat,
                                              interleaved: format.isInterleaved)
            }
            if !state.heardSound, Self.hasSound(converted) { state.heardSound = true }
            state.level = Microphone.level(of: converted)
            state.levelAt = .now
            return silence
        }
        if silence > 0, let quiet = Self.silence(frames: silence, format: format) { write(quiet) }
        write(converted)
    }

    private func write(_ buffer: AVAudioPCMBuffer) {
        lock.withLock { state in
            try? state.file?.write(from: buffer)
            state.clock?.advance(Int64(buffer.frameLength))
        }
        feed.yield(AnalyzerInput(buffer: buffer))
    }

    /// Finishes the last words and closes the file.
    public func finish() async {
        feed.finish()
        do {
            try await analyzer.finalizeAndFinishThroughEndOfInput()
        } catch {
            Self.log.error("A meeting's speech didn't finish: \(error.localizedDescription, privacy: .public)")
        }
        await results.value
        // Without its folder, sound still on its way can't start the file over and wipe what was kept.
        lock.withLock { state in
            state.file = nil
            state.fileURL = nil
        }
    }

    private static func silence(frames: Int64, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        // Filled at most 30 seconds at a time, so one buffer never makes a huge one; a longer gap is filled over the
        // next few. The Mac sleeping pauses the meeting instead, so gaps that long shouldn't come.
        let frames = AVAudioFrameCount(min(frames, Int64(format.sampleRate * 30)))
        guard frames > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        for channel in UnsafeMutableAudioBufferListPointer(buffer.mutableAudioBufferList) {
            if let data = channel.mData { memset(data, 0, Int(channel.mDataByteSize)) }
        }
        return buffer
    }

    private static func hasSound(_ buffer: AVAudioPCMBuffer) -> Bool {
        let count = Int(buffer.frameLength)
        if let samples = buffer.floatChannelData?[0] { return (0 ..< count).contains { samples[$0] != 0 } }
        if let samples = buffer.int16ChannelData?[0] { return (0 ..< count).contains { samples[$0] != 0 } }
        return true
    }
}
