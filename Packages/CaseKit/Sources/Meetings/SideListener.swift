@preconcurrency import AVFoundation
import Input
import os
import Speech

public struct MeetingSpeech: Sendable {
    public enum Failure: LocalizedError {
        case unsupported

        public var errorDescription: String? { "Speech recognition isn't available for this language." }
    }

    let locale: Locale?
    let format: AVAudioFormat

    public static func prepare() async throws -> MeetingSpeech {
        if MeetingReader.isAvailable { return MeetingSpeech(locale: nil, format: SpeechAudio.format) }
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

    static func transcriber(_ locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
    }
}

struct RunClock {
    let sampleRate: Double
    private(set) var start: Double?
    private(set) var frames: Int64 = 0
    static let tolerance: Double = 0.25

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

    func meetingTime(_ secondsIntoRun: Double) -> Double {
        (start ?? 0) + secondsIntoRun
    }
}

public nonisolated final class SideListener: @unchecked Sendable {
    static let log = Logger(subsystem: "com.manav.case", category: "meetings")

    public struct Reread: Sendable {
        public let side: TranscriptLine.Side
        public let file: URL
        public let start: Double
        public let end: Double
    }

    public let side: TranscriptLine.Side
    private let meetingStart: Double
    private let converter: AudioConverter
    private let feed: AsyncStream<AnalyzerInput>.Continuation?
    private let analyzer: SpeechAnalyzer?
    private let results: Task<Void, Never>?
    private let reader: MeetingReader?
    private let lock = OSAllocatedUnfairLock<State>(initialState: State())
    public var hasHeardSound: Bool { lock.withLock { $0.heardSound } }

    public var level: Double {
        lock.withLock { Date.now.timeIntervalSince($0.levelAt) < 0.5 ? $0.level : 0 }
    }

    private struct State {
        var clock: RunClock?
        var file: AVAudioFile?
        var fileURL: URL?
        var written: URL?
        var heardSound = false
        var level = 0.0
        var levelAt = Date.distantPast
    }

    public init(side: TranscriptLine.Side, speech: MeetingSpeech, meetingStart: Double, audioFolder: URL,
                onLine: @escaping @Sendable (TranscriptLine) -> Void) async throws {
        self.side = side
        self.meetingStart = meetingStart
        converter = AudioConverter(to: speech.format)
        let lock = lock
        guard let locale = speech.locale else {
            feed = nil
            analyzer = nil
            results = nil
            reader = MeetingReader(raisesQuiet: side != .them) { line in
                let clock = lock.withLock { $0.clock }
                let start = clock?.meetingTime(line.start) ?? line.start
                let end = clock?.meetingTime(line.end) ?? line.end
                onLine(TranscriptLine(side: side, start: start, end: max(start, end), text: line.text))
            }
            lock.withLock { $0.fileURL = audioFolder }
            return
        }
        reader = nil
        let (audio, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
        self.feed = feed
        let transcriber = MeetingSpeech.transcriber(locale)
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        self.analyzer = analyzer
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

    public func take(_ buffer: AVAudioPCMBuffer, heard: Double?) {
        guard let converted = converter.convert(buffer) else { return }
        let format = converter.format
        let at = (heard ?? hostSeconds()) - meetingStart
        let silence: Int64 = lock.withLock { state in
            if state.clock == nil { state.clock = RunClock(sampleRate: format.sampleRate) }
            let silence = state.clock!.silenceBefore(heardAt: at)
            if state.file == nil, let folder = state.fileURL, let start = state.clock?.start {
                let url = folder.appending(path: "\(side.rawValue)-\(Int(start * 1000)).caf")
                state.written = url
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
        if let reader {
            reader.take(SpeechAudio.samples(buffer))
        } else {
            feed?.yield(AnalyzerInput(buffer: buffer))
        }
    }

    @discardableResult
    public func finish() async -> Reread? {
        if let reader {
            await reader.finish()
        } else {
            feed?.finish()
            do {
                try await analyzer?.finalizeAndFinishThroughEndOfInput()
            } catch {
                Self.log.error("A meeting's speech didn't finish: \(error.localizedDescription, privacy: .public)")
            }
            await results?.value
        }
        return lock.withLock { state -> Reread? in
            state.file = nil
            state.fileURL = nil
            guard reader?.isIncomplete == true, let file = state.written, let clock = state.clock, let start = clock.start else { return nil }
            return Reread(side: side, file: file, start: start, end: clock.meetingTime(Double(clock.frames) / clock.sampleRate))
        }
    }

    public static func reread(_ part: Reread) async -> [TranscriptLine]? {
        do {
            let lines = try await MeetingReader.reread(part.file, raisesQuiet: part.side != .them)
            return lines.map { line in
                TranscriptLine(side: part.side, start: part.start + line.start, end: part.start + max(line.start, line.end), text: line.text)
            }
        } catch {
            log.error("A meeting's recording couldn't be read again: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private static func silence(frames: Int64, format: AVAudioFormat) -> AVAudioPCMBuffer? {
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
