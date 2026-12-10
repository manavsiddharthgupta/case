import Brain
import CaseCore
import Foundation

public struct KnowsChange: Codable, Equatable, Sendable {
    public struct Lines: Codable, Equatable, Sendable {
        public struct Edit: Codable, Equatable, Sendable {
            public var from: String
            public var to: String
        }

        public var add: [String]?
        public var change: [Edit]?
        public var remove: [String]?
    }

    public struct PersonChange: Codable, Equatable, Sendable {
        public var name: String
        public var rename: String?
        public var note: String?
        public var forget: Bool?
    }

    public enum Who: Equatable, Sendable {
        case learner
        case user(removing: Bool)

        var removes: Bool { self == .user(removing: true) }
    }

    public enum Failure: LocalizedError, Equatable {
        case nothingAsked, notUnderstood, changedMeanwhile
        case unsure(String)

        public var errorDescription: String? {
            switch self {
            case .nothingAsked: "Say what to change."
            case .notUnderstood: "Case couldn't make sense of that. Try saying it another way."
            case .changedMeanwhile: "Case was learning about this at the same moment, so nothing was changed. Try again."
            case .unsure(let question): question
            }
        }
    }

    public struct Asked: Sendable {
        public var change: KnowsChange
        public var who: Who

        public func applied(to knows: Knows, at now: Date = .now) -> Knows {
            change.applied(to: knows, by: who, at: now)
        }
    }

    public var you: Lines?
    public var people: [PersonChange]?
    public var apps: [String: String]?
    public var ask: String?

    public init(you: Lines? = nil, people: [PersonChange]? = nil, apps: [String: String]? = nil) {
        self.you = you
        self.people = people
        self.apps = apps
    }

    public static func json(in reply: String) -> Data? {
        guard let start = reply.firstIndex(of: "{"), let end = reply.lastIndex(of: "}"), start < end else { return nil }
        return Data(reply[start...end].utf8)
    }

    public static func parse(_ reply: String) -> KnowsChange? {
        json(in: reply).flatMap { try? JSONDecoder().decode(KnowsChange.self, from: $0) }
    }

    public func applied(to knows: Knows, by who: Who, at now: Date) -> Knows {
        var knows = knows
        if let you { knows.you = Self.apply(you, to: knows.you, removing: who.removes) }
        for (name, note) in apps ?? [:] {
            guard let app = KnownApp(rawValue: name.lowercased()) else { continue }
            knows.apps[app] = Self.changed(knows.apps[app] ?? "", to: note, by: who, longest: AppNotes.longest)
        }
        for change in people ?? [] {
            Self.apply(change, to: &knows, by: who, at: now)
        }
        return knows
    }

    public func withoutStale(from before: Knows, to now: Knows) -> KnowsChange {
        var kept = self
        kept.apps = apps?.filter { name, _ in
            KnownApp(rawValue: name.lowercased()).map { (before.apps[$0] ?? "") == (now.apps[$0] ?? "") } ?? true
        }
        kept.people = people?.filter { Self.touched(by: $0, in: before) == Self.touched(by: $0, in: now) }
        return kept
    }

    static func touched(by change: PersonChange, in knows: Knows) -> [Person] {
        let keys = [change.name, change.rename ?? ""].map(Person.key).filter { !$0.isEmpty }
        return knows.people.filter { person in
            keys.contains { $0 == person.id || $0.hasPrefix(person.id + " ") || person.id.hasPrefix($0 + " ") }
        }
    }

    static func same(_ one: String, _ other: String) -> Bool {
        Person.key(one) == Person.key(other)
    }

    static func apply(_ change: Lines, to lines: [String], removing: Bool) -> [String] {
        var lines = lines
        for edit in change.change ?? [] {
            let to = edit.to.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !to.isEmpty else { continue }
            if let index = lines.firstIndex(where: { same($0, edit.from) }) {
                lines[index] = to
            } else if !lines.contains(where: { same($0, to) }) {
                lines.append(to)
            }
        }
        for line in change.add ?? [] {
            let line = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if !line.isEmpty, !lines.contains(where: { same($0, line) }) { lines.append(line) }
        }
        if removing {
            for line in change.remove ?? [] { lines.removeAll { same($0, line) } }
        }
        return lines
    }

    static func apply(_ change: PersonChange, to knows: inout Knows, by who: Who, at now: Date) {
        let name = change.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = Person.key(name)
        guard !key.isEmpty else { return }
        if who == .learner, knows.forgotten.contains(key) { return }
        let index = knows.people.firstIndex { $0.id == key } ?? sameShorterName(key, among: knows.people)
        if change.forget == true {
            if who.removes, let index { knows.forget(knows.people[index].id) }
            return
        }
        if who != .learner { knows.forgotten.remove(key) }
        var note = change.note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if who == .learner, !note.isEmpty { note = Person.numbersPutBack(from: index.map { knows.people[$0].note } ?? "", into: note) }
        guard let index else {
            if !note.isEmpty, who != .learner || Note.fits(note, longest: PeopleBook.longestNote) {
                knows.people.append(Person(name: name, note: note))
            }
            return
        }
        if !note.isEmpty { knows.people[index].note = changed(knows.people[index].note, to: note, by: who, longest: PeopleBook.longestNote) }
        if name.count > knows.people[index].name.count, key.hasPrefix(knows.people[index].id + " ") { knows.people[index].name = name }
        guard who != .learner, let rename = change.rename?.trimmingCharacters(in: .whitespacesAndNewlines), !Person.key(rename).isEmpty else { return }
        if let other = knows.people.firstIndex(where: { $0.id == Person.key(rename) && $0.id != knows.people[index].id }) {
            let gone = knows.people[index]
            if !knows.people[other].note.contains(gone.note) { knows.people[other].note = Note.joined([knows.people[other].note, gone.note]) }
            knows.people.remove(at: index)
        } else {
            knows.people[index].name = rename
        }
    }

    static func changed(_ old: String, to new: String, by who: Who, longest: Int) -> String {
        let new = new.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !who.removes else { return new }
        if new.isEmpty || Note.lostTooMuch(from: old, to: new) { return old }
        return who == .learner && !Note.fits(new, longest: longest) ? old : new
    }

    static func ask(_ request: String, showing subject: String, knowing knows: Knows, instructions: String,
                    ask: (String, String) async throws -> String, keeping keep: (KnowsChange) -> KnowsChange) async throws -> Asked {
        let request = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty else { throw Failure.nothingAsked }
        let reply = try await ask("""
            About the user, for context only (don't change it here):
            \(knows.youList)

            \(subject)

            What the user wants changed:
            \(request)
            """, instructions)
        guard let change = parse(reply) else { throw Failure.notUnderstood }
        if let question = change.ask?.trimmingCharacters(in: .whitespacesAndNewlines), !question.isEmpty { throw Failure.unsure(question) }
        return Asked(change: keep(change), who: .user(removing: LinesChange.isAskingToRemove(request)))
    }

    static func sameShorterName(_ key: String, among people: [Person]) -> Int? {
        let longer = people.indices.filter { key.hasPrefix(people[$0].id + " ") || people[$0].id.hasPrefix(key + " ") }
        return longer.count == 1 ? longer.first : nil
    }
}

public enum PeopleChange {
    public static func ask(_ request: String, knowing knows: Knows, ask: (String, String) async throws -> String = ClaudeCLI.completeCarefully)
        async throws -> KnowsChange.Asked {
        let people = "People Case knows, each with their note:\n" + Knows.list(knows.peopleToSend(namedFirstIn: request))
        return try await KnowsChange.ask(request, showing: people, knowing: knows, instructions: instructions, ask: ask) { KnowsChange(people: $0.people) }
    }

    public static func apply(_ request: String, to knows: Knows, at now: Date = .now,
                             ask: (String, String) async throws -> String = ClaudeCLI.completeCarefully) async throws -> Knows {
        try await Self.ask(request, knowing: knows, ask: ask).applied(to: knows, at: now)
    }

    static let instructions = """
        You keep the people in the user's life that their assistant, Case, knows about. Each person has one short note. \
        The user tells you what to change. Reply with only a JSON object, nothing else:
        {"people": [{"name": "...", "note": "...", "rename": "...", "forget": true}]}

        - One item per person the request is about. name is the person as the list has it.
        - note is the person's whole note after the change: a few short plain sentences, starting with who they are to \
        the user. Keep everything else in it as it was, word for word; change, add or take out only what the user asked. \
        No labels like "Texting:", no lists, never the same thing twice. Speak to the user as "you" ("You text her on \
        WhatsApp"), never "I" or "the user".
        - rename is the new name, only when the user corrects or changes how a person's name is written. When the user \
        says two people in the list are the same person ("A is B"), rename A to B and they become one.
        - forget is true only when the user asks to forget the person.
        - Write only what the user said or what the note already has. Never add a place, job or detail they didn't say. \
        Use what you know about the user to be specific: name their projects rather than saying "all projects".
        - The user types fast and may be using voice, so names are often misspelled or misheard. Before you add anyone \
        new, compare the name with every name in the list: if it differs by a letter or two, or sounds alike (b and v, \
        p and b, s and sh, a missing or extra letter, like "Rohn" or "Roshan" for Rohan), it is that person. Use the \
        list's spelling in your reply and in every note, never the misspelling. Add a new person only when no name in \
        the list is that close, or the user says it's someone new.
        - If you can't tell who the user means, because a name is close to more than one person in the list or could be \
        someone new, don't guess: reply only {"ask": "Did you mean A or B?"}, naming the people from the list.
        - Change only the people the request is about. When one request is about several people, give each person only \
        their own part. In "with A and B I work on X, and with C on Y", A and B get X and C gets Y.
        - The user may write in Hindi, English or both; write in English. Never add a password, PIN or card number.
        - If the request isn't about people, reply {"people": []}.
        """
}

public enum AppsChange {
    public static func ask(_ request: String, knowing knows: Knows, ask: (String, String) async throws -> String = ClaudeCLI.completeCarefully)
        async throws -> KnowsChange.Asked {
        let notes = KnownApp.allCases.map { app in "- \(app.rawValue) (\(app.name)): " + (knows.note(for: app) ?? "(empty)") }
        let apps = "The apps and their notes:\n" + notes.joined(separator: "\n")
        return try await KnowsChange.ask(request, showing: apps, knowing: knows, instructions: instructions, ask: ask) { KnowsChange(apps: $0.apps) }
    }

    static let instructions = """
        You keep a short note for each app the user's assistant, Case, uses for them: how the user wants it used. The \
        user tells you what to change. Reply with only a JSON object, nothing else:
        {"apps": {"chrome": "...", "messages": "...", "reminders": "...", "contacts": "..."}}

        - Include only the apps the request is about, each with its whole note after the change.
        - A note is a few short plain sentences. Keep related things together in one sentence, like "Profiles: A for \
        work, B for home, C for shopping." No lists, no labels on every sentence, never the same thing twice.
        - Keep everything else in the note as it was, word for word. Change, add or take out only what the user asked.
        - Take something out only when the user asks to remove it. To clear an app's note, give it "".
        - Write only what the user said; never add a detail they didn't say. Speak to the user as "you", never "I".
        - If you can't tell which app the user means, reply only {"ask": "Which app do you mean?"}.
        - The user may write in Hindi, English or both; write in English. Never add a password, PIN or card number.
        - If the request isn't about these apps, reply {"apps": {}}.
        """
}

