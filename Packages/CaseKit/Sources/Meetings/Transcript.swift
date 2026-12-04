import Foundation

/// One meeting as it's kept: what it was, and every line heard, each placed on the meeting's clock.
public struct MeetingRecord: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        /// A call: the mic is the user, the call app's sound is everyone else.
        case call
        /// A meeting in a room, started by the user: everyone is heard through the mic.
        case room
    }

    public var id: String
    public var kind: Kind
    /// "Zoom", "Google Meet", or nil for a meeting in a room.
    public var app: String?
    public var started: Date
    /// Nil while it's going, and after a crash until it's finished on the next launch.
    public var ended: Date?
    /// Spans of the meeting's clock, in seconds, when the user was asking Case something with ⌥⌘. What the mic
    /// heard then was meant for Case, not the meeting.
    public var asides: [ClosedRange<Double>]
    /// Spans when it was paused.
    public var pauses: [ClosedRange<Double>]
    /// Speakers have been looked for in the audio, so the audio isn't needed any more.
    public var speakersFound: Bool?
    /// Claude couldn't write the notes; the transcript is kept, and they can be tried again.
    public var notesFailed: Bool?

    /// How long it went, in whole minutes, at least one. Still going, it's how long so far.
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

/// A line of speech, with when it was said on the meeting's clock.
public struct TranscriptLine: Codable, Equatable, Sendable {
    public enum Side: String, Codable, Sendable {
        /// The user, through the mic on a call.
        case you
        /// The call app's sound: everyone else on the call.
        case them
        /// The mic in a room, where it hears everyone.
        case room
    }

    public var side: Side
    /// Seconds from the start of the meeting.
    public var start: Double
    public var end: Double
    public var text: String
    /// Who said it, once speakers are told apart, like "Speaker 2" or a name.
    public var speaker: String?

    /// Who said it, as a reader sees it: the speaker's name or label, else "You", "Them" or "Someone".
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

/// The transcript made readable: in order, without what the mic heard of the call through the speakers, and
/// without what the user said to Case meanwhile.
public enum Transcript {
    /// How far apart an echo and what it echoes can be, in seconds. The two sides are recognised separately, so
    /// their times differ a little.
    static let echoSlack: Double = 3
    /// The share of a mic line's words that have to be in the call's line for it to be an echo.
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

    /// Without headphones the mic hears the call too: the same words, at about the same time, are the call's. The
    /// two sides are recognised apart, so a word may come out a letter different, like "Sorad" for "Sorab".
    static func isEcho(_ mine: TranscriptLine, of theirs: TranscriptLine) -> Bool {
        guard mine.start <= theirs.end + echoSlack, mine.end >= theirs.start - echoSlack else { return false }
        let mineWords = words(mine.text), theirWords = words(theirs.text)
        guard !mineWords.isEmpty else { return false }
        let shared = mineWords.filter { word in theirWords.contains { alike(word, $0) } }.count
        // A word or two, like "yeah", is too common to call an echo unless it's all the call said too.
        if mineWords.count < 3 { return mineWords.count == theirWords.count && shared == mineWords.count }
        return Double(shared) / Double(mineWords.count) >= echoOverlap
    }

    /// The same word, or one a letter off in a word of four letters or more.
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

    /// A meeting's lines as they're read and asked about: cleaned, with speakers by the names its notes found.
    public static func readable(_ lines: [TranscriptLine], of record: MeetingRecord, notes: MeetingNotes?) -> [TranscriptLine] {
        named(cleaned(lines, asides: record.asides), notes?.speakers ?? [:])
    }

    /// Speakers given the names the notes found for them: "Speaker 2" becomes "Priya".
    public static func named(_ lines: [TranscriptLine], _ names: [String: String]) -> [TranscriptLine] {
        guard !names.isEmpty else { return lines }
        return lines.map { line in
            var line = line
            if let speaker = line.speaker, let name = names[speaker] { line.speaker = name }
            return line
        }
    }

    /// "[12:04] You: …", a line each, for Claude and for reading.
    public static func text(_ lines: [TranscriptLine]) -> String {
        lines.map { "[\(clock($0.start))] \($0.who): \($0.text)" }
        .joined(separator: "\n")
    }

    /// "4:05", or "1:02:03" past an hour.
    public static func clock(_ seconds: Double) -> String {
        let total = Int(max(seconds, 0))
        let (hours, minutes, rest) = (total / 3600, total / 60 % 60, total % 60)
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, rest) : String(format: "%d:%02d", minutes, rest)
    }
}
