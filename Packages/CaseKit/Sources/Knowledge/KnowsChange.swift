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
        public var about: String?
        public var texting: String?
        public var number: String?
        public var close: Bool?
        public var forget: Bool?
    }

    public enum Who: Equatable, Sendable {
        case learner
        case user(removing: Bool)

        var removes: Bool { self == .user(removing: true) }
    }

    public var you: Lines?
    public var people: [PersonChange]?
    public var apps: [String: Lines]?

    public init(you: Lines? = nil, people: [PersonChange]? = nil, apps: [String: Lines]? = nil) {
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
        for (name, lines) in apps ?? [:] {
            guard let app = KnownApp(rawValue: name.lowercased()) else { continue }
            knows.apps[app] = Self.apply(lines, to: knows.apps[app] ?? [], removing: who.removes)
        }
        for change in people ?? [] {
            Self.apply(change, to: &knows, by: who, at: now)
        }
        return knows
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
        let about = change.about?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let index else {
            guard !about.isEmpty else { return }
            knows.people.append(Person(name: name, about: about, numbers: change.number.map { [$0] } ?? [], texting: change.texting,
                                       close: who != .learner && change.close == true))
            return
        }
        var person = knows.people[index]
        if !about.isEmpty, !same(about, person.about) {
            if !person.about.isEmpty { person.before.append(Person.Was(person.about, until: now)) }
            person.about = about
        }
        if let texting = change.texting?.trimmingCharacters(in: .whitespacesAndNewlines), !texting.isEmpty { person.texting = texting }
        if let number = change.number?.trimmingCharacters(in: .whitespaces), !number.isEmpty,
           !person.numbers.contains(where: { $0.filter(\.isNumber).hasSuffix(number.filter(\.isNumber).suffix(10)) }) {
            person.numbers.append(number)
        }
        if let close = change.close, who != .learner { person.close = close }
        if name.count > person.name.count, key.hasPrefix(person.id + " ") { person.name = name }
        knows.people[index] = person
    }

    static func sameShorterName(_ key: String, among people: [Person]) -> Int? {
        let longer = people.indices.filter { key.hasPrefix(people[$0].id + " ") || people[$0].id.hasPrefix(key + " ") }
        return longer.count == 1 ? longer.first : nil
    }
}

public enum PeopleChange {
    public enum Failure: LocalizedError, Equatable {
        case nothingAsked, notUnderstood

        public var errorDescription: String? {
            switch self {
            case .nothingAsked: "Say what to change."
            case .notUnderstood: "Case couldn't make sense of that. Try saying it another way."
            }
        }
    }

    public struct Asked: Sendable {
        public var change: KnowsChange
        public var who: KnowsChange.Who

        public func applied(to knows: Knows, at now: Date = .now) -> Knows {
            change.applied(to: knows, by: who, at: now)
        }
    }

    public static func ask(_ request: String, knowing knows: Knows,
                           ask: (String, String) async throws -> String = { try await ClaudeCLI.complete($0, instructions: $1) })
        async throws -> Asked {
        let request = request.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty else { throw Failure.nothingAsked }
        let named = knows.named(in: request)
        let relevant = knows.close + named.filter { !$0.close }
        let reply = try await ask("People Case knows that may matter here:\n\(Knows.list(relevant))\n\nWhat the user wants changed:\n\(request)",
                                  instructions)
        guard let change = KnowsChange.parse(reply) else { throw Failure.notUnderstood }
        return Asked(change: KnowsChange(people: change.people), who: .user(removing: isAskingToRemove(request)))
    }

    public static func apply(_ request: String, to knows: Knows, at now: Date = .now,
                             ask: (String, String) async throws -> String = { try await ClaudeCLI.complete($0, instructions: $1) })
        async throws -> Knows {
        try await Self.ask(request, knowing: knows, ask: ask).applied(to: knows, at: now)
    }

    static func isAskingToRemove(_ request: String) -> Bool {
        request.lowercased().firstMatch(of: /\b(remove|delete|forget|drop|clear|erase|hata|hatao|mita)\b/) != nil
    }

    static let instructions = """
        You keep the list of people in the user's life that their assistant, Case, knows about. The user tells you what to \
        change. Reply with only a JSON object, nothing else:
        {"people": [{"name": "...", "about": "...", "texting": "...", "number": "...", "close": true, "forget": true}]}

        - One item per person the request is about, with only the fields that change. Use the name as the list has it. \
        The list shows only the people who may matter here; someone else the user names may still be known to Case.
        - about is one short line: who they are to the user, and the one or two things worth knowing, like "Sister, lives in Bengaluru". \
        When it changes, write the whole new line.
        - texting is how the user texts them, like "Hinglish, short".
        - close is true for someone the user deals with all the time, false when the user says they aren't close.
        - forget is true only when the user asks to remove or forget someone.
        - The user may write in Hindi, English or both; write in English. Never add a password, PIN or card number.
        - If the request isn't about people, reply {"people": []}.
        """
}
