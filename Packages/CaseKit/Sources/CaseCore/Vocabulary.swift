import Foundation
import Synchronization

public struct VocabularyEntry: Codable, Hashable, Identifiable, Sendable {
    public var term: String
    public var soundsLike: [String]

    public var id: String { term.lowercased() }

    public init(term: String, soundsLike: [String] = []) {
        self.term = term
        self.soundsLike = soundsLike
    }
}

public nonisolated enum Vocabulary {
    public static let maxEntries = 500
    public static let maxSoundsLike = 16
    public static let maxTermCharacters = 64
    public static let maxBiasedTerms = 128

    public enum Problem: LocalizedError, Equatable {
        case empty, tooLong(String), full, tooManySpellings

        public var errorDescription: String? {
            switch self {
            case .empty: "A word can't be empty."
            case .tooLong(let text): "“\(text)” is longer than \(maxTermCharacters) characters."
            case .full: "The vocabulary holds at most \(maxEntries) words."
            case .tooManySpellings: "A word takes at most \(maxSoundsLike) misheard spellings."
            }
        }
    }

    private static let current = Mutex<[VocabularyEntry]?>(nil)

    public static var saved: [VocabularyEntry] {
        current.withLock { cached in
            if let cached { return cached }
            let loaded = load()
            cached = loaded
            return loaded
        }
    }

    public static func apply(_ entries: [VocabularyEntry]) throws {
        current.withLock { $0 = entries }
        try save(entries)
    }

    public static func load(from url: URL = Paths.vocabulary) -> [VocabularyEntry] {
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([VocabularyEntry].self, from: data)) ?? []
    }

    public static func save(_ entries: [VocabularyEntry], to url: URL = Paths.vocabulary) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(entries).write(to: url, options: .atomic)
    }

    public static func clean(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    public static func same(_ left: String, _ right: String) -> Bool {
        left.lowercased() == right.lowercased()
    }

    public static func parseSoundsLike(_ raw: String) -> [String] {
        raw.split(separator: ",").map { clean(String($0)) }.filter { !$0.isEmpty }
    }

    @discardableResult
    public static func add(_ term: String, soundsLike: [String] = [], to list: inout [VocabularyEntry]) throws(Problem) -> Bool {
        let term = clean(term)
        guard !term.isEmpty else { throw .empty }
        var spellings: [String] = []
        for spelling in soundsLike.map(clean) where !spelling.isEmpty && !same(spelling, term) && !spellings.contains(where: { same($0, spelling) }) {
            spellings.append(spelling)
        }
        if let long = ([term] + spellings).first(where: { $0.count > maxTermCharacters }) { throw .tooLong(long) }
        let existing = list.firstIndex { same($0.term, term) }
        if existing == nil, list.count >= maxEntries { throw .full }
        var merged = existing.map { list[$0].soundsLike } ?? []
        let before = merged.count
        for spelling in spellings where !merged.contains(where: { same($0, spelling) }) {
            merged.append(spelling)
        }
        guard merged.count <= maxSoundsLike else { throw .tooManySpellings }
        if let existing {
            list[existing].soundsLike = merged
            return merged.count != before
        }
        list.append(VocabularyEntry(term: term, soundsLike: merged))
        return true
    }

    public static func replace(_ old: VocabularyEntry, with term: String, soundsLike: [String], in list: inout [VocabularyEntry]) throws(Problem) {
        var edited = list
        guard let index = edited.firstIndex(of: old) else { return }
        edited.remove(at: index)
        var single: [VocabularyEntry] = []
        try add(term, soundsLike: soundsLike, to: &single)
        guard let entry = single.first else { return }
        if edited.contains(where: { same($0.term, entry.term) }) {
            try add(entry.term, soundsLike: entry.soundsLike, to: &edited)
        } else {
            edited.insert(entry, at: index)
        }
        list = edited
    }

    @discardableResult
    public static func remove(_ term: String, from list: inout [VocabularyEntry]) -> Bool {
        let term = clean(term)
        let before = list.count
        list.removeAll { same($0.term, term) }
        return list.count != before
    }

    public static func addingScreenWords(_ screen: [String], after base: [VocabularyEntry]) -> [VocabularyEntry] {
        var seen = Set<String>()
        var out = base.filter { seen.insert($0.term.lowercased()).inserted }
        for raw in screen {
            let term = clean(raw)
            if !term.isEmpty, seen.insert(term.lowercased()).inserted { out.append(VocabularyEntry(term: term)) }
        }
        return out
    }
}
