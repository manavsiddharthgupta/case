import CaseCore
import Foundation
import Safety

public struct Person: Codable, Equatable, Sendable, Identifiable {
    public struct Was: Codable, Equatable, Sendable {
        public var text: String
        public var until: Date

        public init(_ text: String, until: Date) {
            self.text = text
            self.until = until
        }
    }

    public var name: String
    public var about: String
    public var numbers: [String]
    public var texting: String?
    public var close: Bool
    public var before: [Was]

    public init(name: String, about: String, numbers: [String] = [], texting: String? = nil, close: Bool = false, before: [Was] = []) {
        self.name = name
        self.about = about
        self.numbers = numbers
        self.texting = texting
        self.close = close
        self.before = before
    }

    public var id: String { Self.key(name) }

    static func key(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
    }

    public var line: String {
        numbers.isEmpty ? summary : summary + " · " + numbers.joined(separator: ", ")
    }

    public var summary: String {
        guard let texting, !texting.isEmpty else { return name + ": " + about }
        return name + ": " + about + " · texting: " + texting
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        name = try values.decode(String.self, forKey: .name)
        about = try values.decodeIfPresent(String.self, forKey: .about) ?? ""
        numbers = try values.decodeIfPresent([String].self, forKey: .numbers) ?? []
        texting = try values.decodeIfPresent(String.self, forKey: .texting)
        close = try values.decodeIfPresent(Bool.self, forKey: .close) ?? false
        before = try values.decodeIfPresent([Was].self, forKey: .before) ?? []
    }
}

public struct PeopleBook: Sendable {
    public static let mostClose = 20
    static let mostBefore = 3
    static let mostNumbers = 4
    private let url: URL?
    private let forgottenURL: URL?

    public init(url: URL? = Paths.people, forgotten: URL? = Paths.forgottenPeople) {
        self.url = url
        forgottenURL = forgotten
    }

    public var people: [Person] {
        guard let url, let data = try? Data(contentsOf: url) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let people = (try? decoder.decode([Readable<Person>].self, from: data))?.compactMap(\.value) ?? []
        return Dictionary(grouping: people, by: \.id).count == people.count ? people : Self.merged(people)
    }

    public var forgotten: Set<String> {
        guard let forgottenURL, let data = try? Data(contentsOf: forgottenURL) else { return [] }
        return Set((try? JSONDecoder().decode([String].self, from: data)) ?? [])
    }

    public func save(_ people: [Person]) {
        guard let url else { return }
        keepIfUnreadable(url)
        let kept = Self.merged(people.map(Self.cleaned).filter { !$0.name.isEmpty })
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(kept) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    public func save(forgotten: Set<String>) {
        guard let forgottenURL, let data = try? JSONEncoder().encode(forgotten.sorted()) else { return }
        try? FileManager.default.createDirectory(at: forgottenURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: forgottenURL, options: .atomic)
    }

    private func keepIfUnreadable(_ url: URL) {
        guard let data = try? Data(contentsOf: url), !data.isEmpty,
              (try? JSONDecoder().decode([Readable<Person>].self, from: data)) == nil else { return }
        let copy = url.appendingPathExtension("unreadable")
        try? FileManager.default.removeItem(at: copy)
        try? FileManager.default.copyItem(at: url, to: copy)
    }

    static func merged(_ people: [Person]) -> [Person] {
        var seen: [String: Int] = [:]
        var merged: [Person] = []
        for person in people {
            guard let index = seen[person.id] else {
                seen[person.id] = merged.count
                merged.append(person)
                continue
            }
            merged[index].close = merged[index].close || person.close
            merged[index].numbers += person.numbers.filter { !merged[index].numbers.contains($0) }
            if merged[index].about.isEmpty { merged[index].about = person.about }
            if merged[index].texting == nil { merged[index].texting = person.texting }
        }
        return merged
    }

    static func cleaned(_ person: Person) -> Person {
        var person = person
        func clean(_ text: String) -> String {
            Redaction.hidingSecrets(in: text).text.replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespaces)
        }
        person.name = String(clean(person.name).prefix(60))
        person.about = String(clean(person.about).prefix(200))
        person.texting = person.texting.map { String(clean($0).prefix(160)) }.flatMap { $0.isEmpty ? nil : $0 }
        person.numbers = Array(person.numbers.map(clean).filter { !$0.isEmpty }.suffix(mostNumbers))
        person.before = Array(person.before.suffix(mostBefore))
        return person
    }

    public static func named(in text: String, among people: [Person]) -> [Person] {
        let words = Person.key(text).split(separator: " ").map(String.init)
        guard !words.isEmpty else { return [] }
        let said = " " + words.joined(separator: " ") + " "
        let firstNames = Dictionary(grouping: people) { Person.key($0.name).split(separator: " ").first.map(String.init) ?? "" }
        return people.filter { person in
            let name = Person.key(person.name)
            guard !name.isEmpty else { return false }
            if said.contains(" \(name) ") { return true }
            guard let first = name.split(separator: " ").first.map(String.init), first.count >= 3,
                  firstNames[first]?.count == 1 else { return false }
            return words.contains(first)
        }
    }
}

private struct Readable<Value: Decodable>: Decodable {
    var value: Value?

    init(from decoder: Decoder) throws {
        value = try? Value(from: decoder)
    }
}
