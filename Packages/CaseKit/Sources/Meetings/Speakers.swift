@preconcurrency import FluidAudio
import CaseCore
import Foundation
import os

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
    static let sampleRate = 16_000.0

    private var diarizer: OfflineDiarizerManager?
    private let models: URL

    public init(models: URL = Paths.speakerModels) {
        self.models = models
    }

    public static func side(of kind: MeetingRecord.Kind) -> TranscriptLine.Side {
        kind == .call ? .them : .room
    }

    public func find(in folder: URL, side: TranscriptLine.Side) async throws -> [Segment] {
        let audio = try Self.timeline(in: folder, side: side)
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

    static func place(_ samples: [Float], at start: Double, in audio: inout [Float]) {
        let at = max(0, Int((start * sampleRate).rounded()))
        if audio.count < at { audio.append(contentsOf: repeatElement(0, count: at - audio.count)) }
        let overlap = min(audio.count - at, samples.count)
        if overlap > 0 { audio.replaceSubrange(at ..< at + overlap, with: samples[..<overlap]) }
        audio.append(contentsOf: samples[overlap...])
    }

    static func start(of name: String, side: TranscriptLine.Side) -> Double? {
        guard let match = name.wholeMatch(of: /([a-z]+)-(\d+)\.caf/), match.output.1 == side.rawValue,
              let millis = Double(match.output.2) else { return nil }
        return millis / 1000
    }

    public static func label(_ lines: [TranscriptLine], side: TranscriptLine.Side, segments: [Segment]) -> [TranscriptLine] {
        let found = lines.map { line -> String? in
            guard line.side == side else { return nil }
            var talk: [String: Double] = [:]
            for segment in segments {
                let shared = min(line.end, segment.end) - max(line.start, segment.start)
                if shared > 0 { talk[segment.speaker, default: 0] += shared }
            }
            if let most = talk.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }) { return most.key }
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
