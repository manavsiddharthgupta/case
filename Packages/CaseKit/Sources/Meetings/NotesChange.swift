import Foundation
import Safety

/// What the user types on a meeting's page: a fix to its notes, like "it's Cartbook, not Cardbook", or a question
/// about it. Claude sees the notes and the transcript and either changes the notes or answers. It has no tools, so a
/// request can't reach anything but this meeting.
public enum NotesChange {
    public enum Outcome: Equatable, Sendable {
        /// The notes, changed, and a short line saying what changed.
        case changed(MeetingNotes, said: String)
        /// A question, answered; the notes are as they were.
        case answered(String)
    }

    public enum Failure: LocalizedError, Equatable {
        case nothingAsked
        case unreadable
        /// The meeting, or its notes, aren't there to change.
        case gone

        public var errorDescription: String? {
            switch self {
            case .nothingAsked: "Say what to change or ask."
            case .unreadable: "Case couldn't make sense of that. Try saying it another way."
            case .gone: "That meeting's notes aren't there any more."
            }
        }
    }

    /// Changes `notes` as `request` asks, or answers it. `transcript` is the meeting as it reads, names given.
    public static func apply(_ request: String, to notes: MeetingNotes, of record: MeetingRecord, transcript: [TranscriptLine],
                             calendar: Calendar = .current, using ask: NotesWriter.Ask) async throws -> Outcome {
        let request = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty else { throw Failure.nothingAsked }
        let said = Transcript.text(transcript)
        let input = IDNumbers.hiding(in: Redaction.hidingSecrets(in: """
            The meeting's notes now:
            \(describe(notes))

            Transcript, [minutes:seconds] from the start:
            \(String(said.prefix(NotesWriter.longest)))

            What the user says:
            \(request)
            """).text)
        let answer = try await ask(input, instructions)
        guard let outcome = parse(answer, notes: notes, transcript: said + "\n" + request, meetingStart: record.started,
                                  calendar: calendar) else { throw Failure.unreadable }
        return outcome
    }

    /// The notes as Claude reads them: the same JSON it's asked to answer with, action items with their ids.
    static func describe(_ notes: MeetingNotes) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let shown = Raw.Notes(title: notes.title, summary: notes.summary,
                              sections: notes.sections.map { Raw.Section(heading: $0.heading, points: $0.points) },
                              actions: notes.actions.map { Raw.Action(id: $0.id, text: $0.text, owner: $0.owner, when: $0.when, due: nil) },
                              speakers: notes.speakers)
        return (try? encoder.encode(shown)).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    static let instructions = """
        You keep the notes of one of the user's meetings, written from its transcript, which comes from speech \
        recognition, so some words may have been misheard. The user either tells you what to fix in the notes, or \
        asks about the meeting.

        Answer with one JSON object and nothing else: {"reply": string, "notes": object or null}

        - To fix the notes: "notes" is the whole notes, in the same shape you were given, with the change made \
        everywhere it applies, like a misheard name fixed in every place it appears. Keep everything else exactly \
        as it is, word for word. Keep each action item's "id"; a new one has no id. Add "due" as YYYY-MM-DD, or \
        YYYY-MM-DDTHH:MM, only when the user gives an action item a new time. "reply" says what you changed, in \
        one short sentence, like "Changed Cardbook to Cartbook in 3 places."
        - To answer a question: "notes" is null, and "reply" answers it from the transcript and the notes in one to \
        three plain sentences.
        - If nothing needs changing, "notes" is null and "reply" says so.

        Write only what the transcript or the user says; never add names, numbers or facts that aren't in them. \
        Plain text: no markdown, no emoji.
        """

    /// Claude's answer, checked the way new notes are. An action item it kept keeps its reminder.
    static func parse(_ answer: String, notes old: MeetingNotes, transcript: String, meetingStart: Date,
                      calendar: Calendar = .current) -> Outcome? {
        guard let open = answer.firstIndex(of: "{"), let close = answer.lastIndex(of: "}"), open < close,
              let raw = try? JSONDecoder().decode(Raw.self, from: Data(answer[open ... close].utf8)) else { return nil }
        let reply = NotesWriter.tidy(raw.reply ?? "")
        guard let changed = raw.notes else { return reply.isEmpty ? nil : .answered(reply) }
        let title = NotesWriter.tidy(changed.title ?? ""), summary = NotesWriter.tidy(changed.summary ?? "")
        guard !title.isEmpty, !summary.isEmpty else { return nil }
        let said = transcript.lowercased()
        let sections = (changed.sections ?? []).compactMap { section -> MeetingNotes.Section? in
            let points = (section.points ?? []).map(NotesWriter.tidy).filter { !$0.isEmpty }
            let heading = NotesWriter.tidy(section.heading ?? "")
            return points.isEmpty || heading.isEmpty ? nil : MeetingNotes.Section(heading: heading, points: points)
        }
        let actions = (changed.actions ?? []).compactMap { action -> MeetingNotes.Action? in
            let text = NotesWriter.tidy(action.text ?? "")
            guard !text.isEmpty else { return nil }
            let kept = old.actions.first { $0.id == action.id }
            let when = action.when.map(NotesWriter.tidy).flatMap { $0.isEmpty ? nil : $0 }
            return MeetingNotes.Action(
                id: kept?.id ?? UUID().uuidString, text: text, owner: NotesWriter.owner(action.owner, in: said), when: when,
                due: NotesWriter.due(action.due, after: meetingStart, calendar: calendar) ?? (when == kept?.when ? kept?.due : nil),
                reminderID: kept?.reminderID)
        }
        let labels = Set(transcript.matches(of: /\] (Speaker \d+):/).map { String($0.output.1) }).union(old.speakers.keys)
        var speakers: [String: String] = [:]
        for (label, name) in changed.speakers ?? [:] {
            let name = NotesWriter.tidy(name)
            guard labels.contains(label), !name.isEmpty, said.contains(name.lowercased()),
                  !["you", "them"].contains(name.lowercased()) else { continue }
            speakers[label] = name
        }
        let notes = MeetingNotes(title: title, summary: summary, sections: sections, actions: actions, speakers: speakers)
        guard notes != old else { return .answered(reply.isEmpty ? "Nothing needed changing." : reply) }
        return .changed(notes, said: reply.isEmpty ? "Updated the notes." : reply)
    }

    /// Claude's answer as it comes, every field allowed to be missing.
    private struct Raw: Decodable {
        struct Section: Codable {
            var heading: String?
            var points: [String]?
        }

        struct Action: Codable {
            var id: String?
            var text: String?
            var owner: String?
            var when: String?
            var due: String?
        }

        struct Notes: Codable {
            var title: String?
            var summary: String?
            var sections: [Section]?
            var actions: [Action]?
            var speakers: [String: String]?

            init(title: String?, summary: String?, sections: [Section]?, actions: [Action]?, speakers: [String: String]?) {
                self.title = title
                self.summary = summary
                self.sections = sections
                self.actions = actions
                self.speakers = speakers
            }

            private enum Keys: String, CodingKey {
                case title, summary, sections, actions, speakers
            }

            /// A part Claude got wrong, like a speaker given as null, is left out rather than losing the change.
            init(from decoder: Decoder) throws {
                let container = try decoder.container(keyedBy: Keys.self)
                title = try? container.decodeIfPresent(String.self, forKey: .title)
                summary = try? container.decodeIfPresent(String.self, forKey: .summary)
                sections = try? container.decodeIfPresent([Section].self, forKey: .sections)
                actions = try? container.decodeIfPresent([Action].self, forKey: .actions)
                speakers = (try? container.decodeIfPresent([String: String?].self, forKey: .speakers))?.compactMapValues { $0 }
            }

            func encode(to encoder: Encoder) throws {
                var container = encoder.container(keyedBy: Keys.self)
                try container.encode(title, forKey: .title)
                try container.encode(summary, forKey: .summary)
                try container.encode(sections, forKey: .sections)
                try container.encode(actions, forKey: .actions)
                try container.encode(speakers, forKey: .speakers)
            }
        }

        var reply: String?
        var notes: Notes?

        private enum Keys: String, CodingKey {
            case reply, notes
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: Keys.self)
            reply = try? container.decodeIfPresent(String.self, forKey: .reply)
            notes = try? container.decodeIfPresent(Notes.self, forKey: .notes)
        }
    }
}
