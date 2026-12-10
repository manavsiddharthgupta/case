import CaseCore
import Foundation
import Safety

public struct Person: Codable, Equatable, Sendable, Identifiable {
    public var name: String
    public var note: String

    public init(name: String, note: String) {
        self.name = name
        self.note = note
    }

    public var id: String { Self.key(name) }

    static func key(_ name: String) -> String {
        name.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
            .split(whereSeparator: { !$0.isLetter && !$0.isNumber }).joined(separator: " ")
    }

    public var line: String { note.isEmpty ? name : name + ": " + note }

    private static var phoneNumber: Regex<Substring> { /\+?\d[\d\s()-]{6,}\d/ }

    static func hiddenNumber(_ index: Int) -> String { "(number \(index + 1))" }

    public var hidingNumbers: Person {
        var index = 0
        return Person(name: name, note: note.replacing(Self.phoneNumber) { _ in
            defer { index += 1 }
            return Self.hiddenNumber(index)
        })
    }

    static func numbersPutBack(from old: String, into new: String) -> String {
        let numbers = old.matches(of: phoneNumber).map { String($0.output) }
        var note = new
        for (index, number) in numbers.enumerated() {
            note = note.replacing(hiddenNumber(index), with: number)
        }
        note = note.replacing(/\s*(\w+:\s*)?\(number \d+\)\.?/, with: "").replacing(/\s+([.,;])/) { String($0.output.1) }
        return Note.joined([note] + numbers.filter { !note.contains($0) }.map { "Number: " + $0 })
    }

    private enum CodingKeys: String, CodingKey {
        case name, note, lines, about, texting, numbers
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        name = try values.decode(String.self, forKey: .name)
        if let note = try values.decodeIfPresent(String.self, forKey: .note) {
            self.note = note
            return
        }
        if let lines = try values.decodeIfPresent([String].self, forKey: .lines) {
            note = Note.joined(lines)
            return
        }
        let about = try values.decodeIfPresent(String.self, forKey: .about) ?? ""
        let texting = try values.decodeIfPresent(String.self, forKey: .texting).map(Self.texting)
        let numbers = try values.decodeIfPresent([String].self, forKey: .numbers) ?? []
        note = Note.joined([about] + [texting].compactMap(\.self) + numbers.map { "Number: " + $0 })
    }

    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(name, forKey: .name)
        try values.encode(note, forKey: .note)
    }

    static func texting(_ how: String) -> String {
        let apps = ["whatsapp", "imessage", "messages", "telegram", "sms", "signal", "instagram"]
        return (apps.contains { how.lowercased().contains($0) } ? "You text them on " : "You text them in ") + how
    }
}

public enum Note {
    public static func joined(_ parts: [String]) -> String {
        parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
            .map { $0.last.map { ".!?".contains($0) } == true ? $0 : $0 + "." }
            .joined(separator: " ")
    }

    public static func cleaned(_ text: String, longest: Int) -> String {
        let flat = Redaction.hidingSecrets(in: text).text.replacing(/\s+/, with: " ").trimmingCharacters(in: .whitespaces)
        guard flat.count > longest else { return flat }
        let cut = flat.prefix(longest)
        return String(cut.lastIndex(where: { ".!?".contains($0) }).map { cut[...$0] } ?? cut)
    }

    static func fits(_ text: String, longest: Int) -> Bool {
        text.count <= longest
    }

    static func lostTooMuch(from old: String, to new: String) -> Bool {
        old.count >= 40 && new.count < old.count / 2
    }
}

public struct PeopleBook: Sendable {
    static let longestNote = 400
    static let mostSent = 150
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
            if !merged[index].note.contains(person.note) { merged[index].note = Note.joined([merged[index].note, person.note]) }
        }
        return merged
    }

    static func cleaned(_ person: Person) -> Person {
        Person(name: Note.cleaned(person.name, longest: 60), note: Note.cleaned(person.note, longest: longestNote))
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
