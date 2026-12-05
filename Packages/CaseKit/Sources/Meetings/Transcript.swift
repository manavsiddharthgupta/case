import Foundation

public struct MeetingRecord: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case call
        case room
    }

    public var id: String
    public var kind: Kind
    public var app: String?
    public var started: Date
    /// Nil while it's going, and after a crash until it's finished on the next launch.
    public var ended: Date?
    public var asides: [ClosedRange<Double>]
    public var pauses: [ClosedRange<Double>]
    public var speakersFound: Bool?
    public var notesFailed: Bool?

    public func minutes(now: Date = .now) -> Int {
        max(1, Int(((ended ?? now).timeIntervalSince(started) / 60).rounded()))
    }

    public init(id: String = UUID().uuidString, kind: Kind, app: String? = nil, started: Date, ended: Date? = nil,
                asides: [ClosedRange<Double>] = [], pauses: [ClosedRange<Double>] = []) {
        self.id = id
        self.kind = kind
        self.app = app
        self.started = started
        self.ended = ended
        self.asides = asides
        self.pauses = pauses
    }
}

public struct TranscriptLine: Codable, Equatable, Sendable {
    public enum Side: String, Codable, Sendable {
        case you
        case them
        case room
    }

    public var side: Side
    public var start: Double
    public var end: Double
    public var text: String
    public var speaker: String?

    public var who: String {
        speaker ?? (side == .you ? "You" : side == .them ? "Them" : "Someone")
    }

    public init(side: Side, start: Double, end: Double, text: String, speaker: String? = nil) {
        self.side = side
        self.start = start
        self.end = end
        self.text = text
        self.speaker = speaker
    }
}

public enum Transcript {
    static let echoSlack: Double = 3
    static let echoOverlap: Double = 0.6

    public static func cleaned(_ lines: [TranscriptLine], asides: [ClosedRange<Double>] = []) -> [TranscriptLine] {
        let them = lines.filter { $0.side == .them }
        return lines
            .filter { line in
                guard line.side != .them else { return true }
                if asides.contains(where: { $0.overlaps(line.start ... max(line.start, line.end)) }) { return false }
                return line.side == .room || !them.contains { isEcho(line, of: $0) }
            }
            .filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .sorted { ($0.start, $0.end) < ($1.start, $1.end) }
    }

    static func isEcho(_ mine: TranscriptLine, of theirs: TranscriptLine) -> Bool {
        guard mine.start <= theirs.end + echoSlack, mine.end >= theirs.start - echoSlack else { return false }
        let mineWords = words(mine.text), theirWords = words(theirs.text)
        guard !mineWords.isEmpty else { return false }
        let shared = mineWords.filter { word in theirWords.contains { alike(word, $0) } }.count
        if mineWords.count < 3 { return mineWords.count == theirWords.count && shared == mineWords.count }
        return Double(shared) / Double(mineWords.count) >= echoOverlap
    }

    static func alike(_ a: String, _ b: String) -> Bool {
        if a == b { return true }
        guard min(a.count, b.count) >= 4, abs(a.count - b.count) <= 1 else { return false }
        let a = Array(a), b = Array(b)
        var previous = Array(0 ... b.count)
        for i in 1 ... a.count {
            var current = [i] + Array(repeating: 0, count: b.count)
            for j in 1 ... b.count {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (a[i - 1] == b[j - 1] ? 0 : 1))
            }
            previous = current
        }
        return previous[b.count] <= 1
    }

    static func words(_ text: String) -> [String] {
        text.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init)
    }

    public static func readable(_ lines: [TranscriptLine], of record: MeetingRecord, notes: MeetingNotes?) -> [TranscriptLine] {
        named(cleaned(lines, asides: record.asides), notes?.speakers ?? [:])
    }

    public static func named(_ lines: [TranscriptLine], _ names: [String: String]) -> [TranscriptLine] {
        guard !names.isEmpty else { return lines }
        return lines.map { line in
            var line = line
            if let speaker = line.speaker, let name = names[speaker] { line.speaker = name }
            return line
        }
    }

    public static func text(_ lines: [TranscriptLine]) -> String {
        lines.map { "[\(clock($0.start))] \($0.who): \($0.text)" }
        .joined(separator: "\n")
    }

    public static func clock(_ seconds: Double) -> String {
        let total = Int(max(seconds, 0))
        let (hours, minutes, rest) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }
}
