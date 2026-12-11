import Foundation

public struct Project: Sendable, Equatable, Identifiable {
    public var name: String
    public var notes: Int

    public init(name: String, notes: Int) {
        self.name = name
        self.notes = notes
    }

    public var id: String { name }
}

public enum ProjectError: LocalizedError, Equatable {
    case noName
    case unknown(String, known: [String])

    public var errorDescription: String? {
        switch self {
        case .noName:
            "A project needs a name."
        case .unknown(let name, let known):
            "There's no project called \u{201C}\(name)\u{201D}. "
                + (known.isEmpty ? "There are no projects yet." : "The projects are: \(known.joined(separator: ", ")).")
        }
    }
}

public struct ProjectCreated: Sendable, Equatable {
    public var name: String
    public var isNew: Bool
}

public struct ProjectRenamed: Sendable, Equatable {
    public var name: String
    public var merged: Bool
    public var moved: Int
}

public struct ProjectDeleted: Sendable, Equatable {
    public var name: String
    public var unlinked: Int
}

public struct NotesMoved: Sendable, Equatable {
    public var project: String?
    public var moved: [Entry]
    public var missing: [String]
}

enum ProjectName {
    static let longest = 40

    static func cleaned(_ name: String?) -> String? {
        guard let name else { return nil }
        let words = NotesStore.clean(name).split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let cut = String(words.prefix(longest)).trimmingCharacters(in: .whitespaces)
        return cut.isEmpty ? nil : cut
    }

    static func same(_ one: String, _ other: String) -> Bool {
        one.caseInsensitiveCompare(other) == .orderedSame
    }
}

// Projects made with create_project, in the order they were made. A project is also any name a note already uses,
// so this list only matters for projects with no notes yet.
struct ProjectBook: Sendable {
    let url: URL

    var names: [String] {
        guard let data = try? Data(contentsOf: url), let names = try? JSONDecoder().decode([String].self, from: data) else { return [] }
        return names.compactMap(ProjectName.cleaned)
    }

    func add(_ name: String) throws {
        try save(names + [name])
    }

    func rename(_ old: String, to new: String) throws {
        let names = names
        let position = names.firstIndex { ProjectName.same($0, old) } ?? names.endIndex
        var renamed = names.filter { !ProjectName.same($0, old) }
        renamed.insert(new, at: min(position, renamed.endIndex))
        try save(renamed)
    }

    func remove(_ name: String) throws {
        try save(names.filter { !ProjectName.same($0, name) })
    }

    private func save(_ names: [String]) throws {
        var kept: [String] = []
        for name in names where !kept.contains(where: { ProjectName.same($0, name) }) { kept.append(name) }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        try encoder.encode(kept).write(to: url, options: .atomic)
    }
}
