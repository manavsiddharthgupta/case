@preconcurrency import FluidAudio
import CaseCore
import Foundation
import os

/// Tells the people in a meeting apart by their voices, once it's over. On a call only the others are, since the
/// mic is the user; in a room everyone is, the user too, and the user can't be told from the rest. The models
/// download the first time, into Case's own folder.
public actor Speakers {
    public struct Segment: Equatable, Sendable {
        public var speaker: String
        public var start: Double
        public var end: Double

        public init(speaker: String, start: Double, end: Double) {
            self.speaker = speaker
            self.start = start
            self.end = end
        }
    }

    static let log = Logger(subsystem: "com.manav.case", category: "meetings")
    /// What the models take.
    static let sampleRate = 16_000.0

    private var diarizer: OfflineDiarizerManager?
    private let models: URL

    public init(models: URL = Paths.speakerModels) {
        self.models = models
    }

    /// The side whose voices are told apart: the call's sound, or the room's.
    public static func side(of kind: MeetingRecord.Kind) -> TranscriptLine.Side {
        kind == .call ? .them : .room
    }

    /// Who spoke when on one side, its sound files joined on the meeting's clock.
    public func find(in folder: URL, side: TranscriptLine.Side) async throws -> [Segment] {
        let audio = try Self.timeline(in: folder, side: side)
        // Under two seconds of sound there's nobody to tell apart.
        guard audio.contains(where: { $0 != 0 }), Double(audio.count) / Self.sampleRate > 2 else { return [] }
        let diarizer = try await prepared()
        let result = try await diarizer.process(audio: audio)
        return result.segments.map { Segment(speaker: $0.speakerId, start: Double($0.startTimeSeconds), end: Double($0.endTimeSeconds)) }
    }

    private func prepared() async throws -> OfflineDiarizerManager {
        if let diarizer { return diarizer }
        let manager = OfflineDiarizerManager()
        try FileManager.default.createDirectory(at: models, withIntermediateDirectories: true)
        try await manager.prepareModels(directory: models)
        diarizer = manager
        return manager
    }

    /// One side's sound, from the start of the meeting: each file put where it started, silence between.
    static func timeline(in folder: URL, side: TranscriptLine.Side) throws -> [Float] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        let files = names.compactMap { name in start(of: name, side: side).map { (url: folder.appending(path: name), start: $0) } }
            .sorted { $0.start < $1.start }
        let converter = AudioConverter()
        var audio: [Float] = []
        for file in files {
            guard let samples = try? converter.resampleAudioFile(file.url), !samples.isEmpty else { continue }
            place(samples, at: file.start, in: &audio)
        }
        return audio
    }

    /// Puts `samples` at `start` seconds, after silence if there's a gap, over what's there if they overlap.
    static func place(_ samples: [Float], at start: Double, in audio: inout [Float]) {
        let at = max(0, Int((start * sampleRate).rounded()))
        if audio.count < at { audio.append(contentsOf: repeatElement(0, count: at - audio.count)) }
        let overlap = min(audio.count - at, samples.count)
        if overlap > 0 { audio.replaceSubrange(at ..< at + overlap, with: samples[..<overlap]) }
        audio.append(contentsOf: samples[overlap...])
    }

    /// "them-11340.caf" started 11.34 seconds in. Nil for another side's file, or one that isn't sound.
    static func start(of name: String, side: TranscriptLine.Side) -> Double? {
        guard let match = name.wholeMatch(of: /([a-z]+)-(\d+)\.caf/), match.output.1 == side.rawValue,
              let millis = Double(match.output.2) else { return nil }
        return millis / 1000
    }

    /// Gives each line of `side` the speaker whose talk it overlaps most, named "Speaker 1", "Speaker 2" and so on
    /// in the order they first speak. With only one voice there's nobody to tell apart, so the lines are left as
    /// they were.
    public static func label(_ lines: [TranscriptLine], side: TranscriptLine.Side, segments: [Segment]) -> [TranscriptLine] {
        let found = lines.map { line -> String? in
            guard line.side == side else { return nil }
            var talk: [String: Double] = [:]
            for segment in segments {
                let shared = min(line.end, segment.end) - max(line.start, segment.start)
                if shared > 0 { talk[segment.speaker, default: 0] += shared }
            }
            if let most = talk.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }) { return most.key }
            // A line too short to overlap anyone goes to whoever spoke nearest it.
            return segments.min { distance($0, line) < distance($1, line) }.flatMap { distance($0, line) < 2 ? $0.speaker : nil }
        }
        var order: [String] = []
        for case let speaker? in found where !order.contains(speaker) { order.append(speaker) }
        guard order.count > 1 else { return lines }
        return zip(lines, found).map { line, speaker in
            var line = line
            if let speaker, let index = order.firstIndex(of: speaker) { line.speaker = "Speaker \(index + 1)" }
            return line
        }
    }

    private static func distance(_ segment: Segment, _ line: TranscriptLine) -> Double {
        max(0, max(segment.start - line.end, line.start - segment.end))
    }
}
