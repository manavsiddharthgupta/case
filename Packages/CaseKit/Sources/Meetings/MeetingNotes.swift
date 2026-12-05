import Foundation
import Safety

public struct MeetingNotes: Codable, Equatable, Sendable {
    public struct Section: Codable, Equatable, Sendable {
        public var heading: String
        public var points: [String]

        public init(heading: String, points: [String]) {
            self.heading = heading
            self.points = points
        }
    }

    public struct Action: Codable, Equatable, Identifiable, Sendable {
        public static let you = "You"

        public var id: String
        public var text: String
        public var owner: String?
        public var when: String?
        public var due: Date?
        public var reminderID: String?

        public var isSomeoneElses: Bool { owner != nil && owner != Self.you }

        public func reminderDate(now: Date = .now, calendar: Calendar = .current) -> Date {
            if let due, due > now { return due }
            let nine = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: now)!
            return nine > now ? nine : calendar.date(byAdding: .day, value: 1, to: nine)!
        }

        public init(id: String = UUID().uuidString, text: String, owner: String? = nil, when: String? = nil, due: Date? = nil,
                    reminderID: String? = nil) {
            self.id = id
            self.text = text
            self.owner = owner
            self.when = when
            self.due = due
            self.reminderID = reminderID
        }
    }

    public var title: String
    public var summary: String
    public var sections: [Section]
    public var actions: [Action]
    public var speakers: [String: String]

    public func keepingReminders(from latest: MeetingNotes) -> MeetingNotes {
        var notes = self
        for index in notes.actions.indices where notes.actions[index].reminderID == nil {
            notes.actions[index].reminderID = latest.actions.first { $0.id == notes.actions[index].id }?.reminderID
        }
        return notes
    }

    public init(title: String, summary: String, sections: [Section] = [], actions: [Action] = [], speakers: [String: String] = [:]) {
        self.title = title
        self.summary = summary
        self.sections = sections
        self.actions = actions
        self.speakers = speakers
    }
}

public enum NotesWriter {
    public typealias Ask = @Sendable (_ text: String, _ instructions: String) async throws -> String

    public enum Failure: LocalizedError, Equatable {
        case nothingSaid
        case unreadable

        public var errorDescription: String? {
            switch self {
            case .nothingSaid: "Nothing was said in that meeting."
            case .unreadable: "Claude's notes for that meeting couldn't be read."
            }
        }
    }

    static let maxActions = 4

    static let longest = 250_000

    public static func write(_ record: MeetingRecord, lines: [TranscriptLine], calendar: Calendar = .current,
                             using ask: Ask) async throws -> MeetingNotes {
        guard let input = input(record, lines: lines, calendar: calendar) else { throw Failure.nothingSaid }
        var lastError: Error = Failure.unreadable
        for _ in 0 ..< 2 {
            do {
                let answer = try await ask(input, instructions)
                if let notes = parse(answer, transcript: input, meetingStart: record.started, calendar: calendar) { return notes }
                lastError = Failure.unreadable
            } catch {
                lastError = error
            }
        }
        throw lastError
    }

    public static func input(_ record: MeetingRecord, lines: [TranscriptLine], calendar: Calendar = .current) -> String? {
        let cleaned = Transcript.cleaned(lines, asides: record.asides)
        guard !cleaned.isEmpty else { return nil }
        var transcript = Transcript.text(cleaned)
        if transcript.count > longest { transcript = String(transcript.prefix(longest)) + "\n[The rest of the meeting is cut off.]" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "EEEE yyyy-MM-dd 'at' HH:mm"
        let when = formatter.string(from: record.started)
        let minutes = record.minutes(now: record.started.addingTimeInterval(cleaned.last?.end ?? 0))
        let what = switch record.kind {
        case .call: "A \(record.app ?? "video") call. \"You\" is the user; \"Them\" is the others on the call"
        case .room: "A meeting in a room, heard through the user's microphone. Everyone, the user too, is heard as one"
        }
        let speakers = Set(cleaned.compactMap(\.speaker)).isEmpty
            ? "" : " Lines marked \"Speaker 1\", \"Speaker 2\" and so on are different people, told apart by their voices."
        let text = """
            \(what).\(speakers)
            It started on \(when) and lasted \(minutes) min.

            Transcript, [minutes:seconds] from the start:
            \(transcript)
            """
        return IDNumbers.hiding(in: Redaction.hidingSecrets(in: text).text)
    }

    static let instructions = """
        You write the notes for a meeting from its transcript, for the user, who was in it. The transcript comes from \
        speech recognition, so some words may be misheard; read them in context.

        Answer with one JSON object and nothing else, shaped like this:
        {"title": string, "summary": string, "sections": [{"heading": string, "points": [string]}], \
        "actions": [{"text": string, "owner": string or null, "when": string or null, "due": string or null}], \
        "speakers": {label: name}}

        - title: what the meeting was about, in 2 to 6 words. Not "Meeting" or "Call" on its own.
        - summary: 1 to 3 plain sentences: what was decided and what happens next.
        - sections: the main topics, in the order they came up, each with a short heading and 1 to 5 short points. A \
        short meeting has one or two sections; never more than six.
        - actions: only the few things that really matter after the meeting, at most four, most important first: \
        commitments with a person or a deadline, not every small step or idea mentioned. Merge steps of the same \
        piece of work into one. Each is what someone said they or the user would do. "text" starts with a verb. "owner" is "You" for the \
        user, or the name of the person as it was said in the meeting, or null when nobody was named. "when" is the \
        time as it was said, like "by Friday", or null. "due" is that day as YYYY-MM-DD, or YYYY-MM-DDTHH:MM when a \
        time was said, worked out from the date the meeting was on; null when no time was said. No actions is fine.
        - speakers: for labels like "Speaker 2", the person's name, only when the transcript makes clear who it is, \
        like someone introducing themselves. Leave out any you can't tell. Never name "You" or "Them".

        Write only what the transcript says; never add names, numbers or facts that aren't in it. Write in the \
        language the meeting was in, in plain text: no markdown, no emoji.
        """

    static func parse(_ answer: String, transcript: String, meetingStart: Date, calendar: Calendar = .current) -> MeetingNotes? {
        guard let open = answer.firstIndex(of: "{"), let close = answer.lastIndex(of: "}"), open < close,
              let raw = try? JSONDecoder().decode(Raw.self, from: Data(answer[open ... close].utf8)) else { return nil }
        let title = tidy(raw.title)
        let summary = tidy(raw.summary)
        guard !title.isEmpty, !summary.isEmpty else { return nil }
        let said = transcript.lowercased()
        let sections = (raw.sections ?? []).compactMap { section -> MeetingNotes.Section? in
            let points = (section.points ?? []).map(tidy).filter { !$0.isEmpty }
            let heading = tidy(section.heading ?? "")
            return points.isEmpty || heading.isEmpty ? nil : MeetingNotes.Section(heading: heading, points: points)
        }
        let actions = (raw.actions ?? []).prefix(maxActions).compactMap { action -> MeetingNotes.Action? in
            let text = tidy(action.text ?? "")
            guard !text.isEmpty else { return nil }
            return MeetingNotes.Action(text: text, owner: owner(action.owner, in: said), when: action.when.map(tidy).flatMap { $0.isEmpty ? nil : $0 },
                                       due: due(action.due, after: meetingStart, calendar: calendar))
        }
        let labels = Set(transcript.matches(of: /\] (Speaker \d+):/).map { String($0.output.1) })
        var speakers: [String: String] = [:]
        for (label, name) in raw.speakers ?? [:] {
            let name = tidy(name)
            guard labels.contains(label), !name.isEmpty, said.contains(name.lowercased()),
                  !["you", "them"].contains(name.lowercased()) else { continue }
            speakers[label] = name
        }
        return MeetingNotes(title: title, summary: summary, sections: sections, actions: actions, speakers: speakers)
    }

    static func owner(_ owner: String?, in said: String) -> String? {
        guard let owner = owner.map(tidy), !owner.isEmpty, owner.lowercased() != "null" else { return nil }
        if ["you", "me", "the user"].contains(owner.lowercased()) { return MeetingNotes.Action.you }
        let words = owner.lowercased().split(whereSeparator: { !$0.isLetter })
        return !words.isEmpty && words.allSatisfy({ said.contains($0) }) ? owner : nil
    }

    static func due(_ text: String?, after meetingStart: Date, calendar: Calendar = .current) -> Date? {
        guard let text, let match = text.wholeMatch(of: /(\d{4})-(\d{2})-(\d{2})(?:[T ](\d{2}):(\d{2}))?/) else { return nil }
        var parts = DateComponents()
        parts.year = Int(match.output.1)
        parts.month = Int(match.output.2)
        parts.day = Int(match.output.3)
        parts.hour = match.output.4.flatMap { Int($0) } ?? 9
        parts.minute = match.output.5.flatMap { Int($0) } ?? 0
        guard let date = calendar.date(from: parts), calendar.component(.day, from: date) == parts.day,
              date >= calendar.startOfDay(for: meetingStart) else { return nil }
        return date
    }

    static func tidy(_ text: String) -> String {
        text.replacing(/\*\*|__|`/, with: "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private struct Raw: Decodable {
        struct Section: Decodable {
            var heading: String?
            var points: [String]?
        }

        struct Action: Decodable {
            var text: String?
            var owner: String?
            var when: String?
            var due: String?
        }

        var title: String
        var summary: String
        var sections: [Section]?
        var actions: [Action]?
        var speakers: [String: String]?

        private enum Keys: String, CodingKey {
            case title, summary, sections, actions, speakers
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: Keys.self)
            title = try container.decode(String.self, forKey: .title)
            summary = try container.decode(String.self, forKey: .summary)
            sections = try? container.decodeIfPresent([Section].self, forKey: .sections)
            actions = try? container.decodeIfPresent([Action].self, forKey: .actions)
            speakers = (try? container.decodeIfPresent([String: String?].self, forKey: .speakers))?.compactMapValues { $0 }
        }
    }
}
