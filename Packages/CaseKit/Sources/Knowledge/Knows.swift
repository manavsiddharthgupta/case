import CaseCore
import Foundation
import Synchronization

public struct Knows: Sendable, Equatable {
    public var you: [String]
    public var people: [Person]
    public var apps: [KnownApp: [String]]
    public var forgotten: Set<String>

    public init(you: [String] = [], people: [Person] = [], apps: [KnownApp: [String]] = [:], forgotten: Set<String> = []) {
        self.you = you
        self.people = people
        self.apps = apps
        self.forgotten = forgotten
    }

    public var close: [Person] { Array(people.filter(\.close).prefix(PeopleBook.mostClose)) }

    public func person(_ id: String) -> Person? { people.first { $0.id == id } }

    public func named(in text: String) -> [Person] { PeopleBook.named(in: text, among: people) }

    public func changed(since before: Knows) -> Set<String> {
        var changed = Set(you).subtracting(before.you)
        for app in KnownApp.allCases { changed.formUnion(Set(apps[app] ?? []).subtracting(before.apps[app] ?? [])) }
        for person in people where before.person(person.id) != person { changed.insert(person.id) }
        return changed
    }

    public mutating func forget(_ id: String) {
        let renamed = people.filter { $0.id.hasPrefix(id + " ") }
        let gone = person(id)?.id ?? (renamed.count == 1 ? renamed[0].id : id)
        people.removeAll { $0.id == gone }
        forgotten.formUnion([id, gone])
    }

    public static func list(_ people: [Person]) -> String {
        people.isEmpty ? "(nobody yet)" : people.map { "- " + $0.summary + ($0.close ? " [close]" : "") }.joined(separator: "\n")
    }
}

public struct MemoryFull: LocalizedError, Equatable {
    public init() {}

    public var errorDescription: String? { "Memory is full here, so nothing was changed. Remove something you don't need first." }
}

public struct KnowsStore: Sendable {
    private static let writing = Mutex(())

    let about: AboutYou
    let book: PeopleBook
    let apps: URL?

    public init(about: URL? = Paths.aboutYou, people: URL? = Paths.people, apps: URL? = Paths.appNotes, forgotten: URL? = Paths.forgottenPeople) {
        self.about = AboutYou(url: about)
        book = PeopleBook(url: people, forgotten: forgotten)
        self.apps = apps
    }

    public init(folder: URL) {
        self.init(about: folder.appending(path: "you.md"), people: folder.appending(path: "people.json"),
                  apps: folder.appending(path: "apps", directoryHint: .isDirectory), forgotten: folder.appending(path: "forgotten.json"))
    }

    public func load() -> Knows {
        Knows(you: about.lines, people: book.people,
              apps: Dictionary(uniqueKeysWithValues: KnownApp.allCases.map { ($0, AppNotes($0, folder: apps).lines) }),
              forgotten: book.forgotten)
    }

    @discardableResult
    public func update(_ change: (inout Knows) throws -> Void) rethrows -> Knows {
        try Self.writing.withLock { _ in
            let old = load()
            var knows = old
            try change(&knows)
            return write(knows, over: old)
        }
    }

    @discardableResult
    public func save(_ knows: Knows) -> Knows {
        update { $0 = knows }
    }

    private func write(_ knows: Knows, over old: Knows) -> Knows {
        if knows.you != old.you { about.save(lines: knows.you) }
        if knows.people != old.people { book.save(knows.people) }
        if knows.forgotten != old.forgotten { book.save(forgotten: knows.forgotten) }
        for app in KnownApp.allCases where (knows.apps[app] ?? []) != (old.apps[app] ?? []) {
            AppNotes(app, folder: apps).save(lines: knows.apps[app] ?? [])
        }
        return load()
    }

    public static func moveOldFiles(support: URL = Paths.support, to knows: URL = Paths.knows) {
        AboutYou.moveOldFile(from: support.appending(path: "about-you.md"), to: knows.appending(path: "you.md"))
        try? FileManager.default.removeItem(at: knows.appending(path: "history.jsonl"))
    }
}
