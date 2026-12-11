import CryptoKit
import Foundation
import GRDB

final class NotesIndex: Sendable {
    private let database: DatabaseQueue

    init(file: URL?) throws {
        if let file {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            database = try DatabaseQueue(path: file.path)
        } else {
            database = try DatabaseQueue()
        }
        var migrator = DatabaseMigrator()
        migrator.eraseDatabaseOnSchemaChange = true
        migrator.registerMigration("notes") { db in
            try db.execute(sql: """
                CREATE TABLE files (name TEXT PRIMARY KEY, modified REAL NOT NULL);
                CREATE TABLE entries (
                    id TEXT PRIMARY KEY, file TEXT NOT NULL, at REAL NOT NULL, day TEXT NOT NULL,
                    text TEXT NOT NULL, source TEXT NOT NULL, hash TEXT NOT NULL,
                    link TEXT, project TEXT, reminder TEXT);
                CREATE INDEX entries_day ON entries(day);
                CREATE VIRTUAL TABLE chunks USING fts5(text, entry UNINDEXED, tokenize = 'unicode61 remove_diacritics 2');
                CREATE TABLE summaries (day TEXT PRIMARY KEY, text TEXT NOT NULL, hash TEXT NOT NULL);
                -- Keyed by the text, not the note, so a vector outlives reindexing and is shared by equal texts.
                CREATE TABLE vectors (hash TEXT PRIMARY KEY, model TEXT NOT NULL, vector BLOB NOT NULL);
                """)
        }
        migrator.registerMigration("learned notes") { db in
            try db.execute(sql: "ALTER TABLE entries ADD COLUMN learned INTEGER NOT NULL DEFAULT 0")
            // Reads every notes file again so older notes get their learned mark.
            try db.execute(sql: "DELETE FROM files")
        }
        try migrator.migrate(database)
    }

    // MARK: Files

    func indexed() throws -> [String: Date] {
        try database.read { db in
            try Row.fetchAll(db, sql: "SELECT name, modified FROM files").reduce(into: [:]) { files, row in
                files[row["name"]] = Date(timeIntervalSinceReferenceDate: row["modified"])
            }
        }
    }

    func replace(_ name: String, modified: Date, with entries: [Entry], calendar: Calendar) throws {
        try database.write { db in
            try remove(name, in: db)
            try db.execute(sql: "INSERT INTO files VALUES (?, ?)", arguments: [name, modified.timeIntervalSinceReferenceDate])
            for entry in entries { try insert(entry, file: name, calendar: calendar, in: db) }
        }
    }

    func append(_ entry: Entry, to name: String, modified: Date, calendar: Calendar) throws {
        try database.write { db in
            try db.execute(sql: "INSERT OR REPLACE INTO files VALUES (?, ?)", arguments: [name, modified.timeIntervalSinceReferenceDate])
            try insert(entry, file: name, calendar: calendar, in: db)
        }
    }

    private func insert(_ entry: Entry, file name: String, calendar: Calendar, in db: Database) throws {
        try db.execute(sql: """
            INSERT OR REPLACE INTO entries (id, file, at, day, text, source, hash, link, project, reminder, learned)
            VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
            """, arguments: [
            entry.id, name, entry.at.timeIntervalSinceReferenceDate, Day(entry.at, in: calendar).description, entry.text,
            entry.source.stored, Self.hash(entry.text), entry.link?.absoluteString, entry.project, entry.reminder, entry.isLearned,
        ])
        try db.execute(sql: "DELETE FROM chunks WHERE entry = ?", arguments: [entry.id])
        try db.execute(sql: "INSERT INTO chunks VALUES (?, ?)", arguments: [entry.text, entry.id])
    }

    func remove(_ name: String) throws {
        try database.write { try remove(name, in: $0) }
    }

    private func remove(_ name: String, in db: Database) throws {
        try db.execute(sql: "DELETE FROM chunks WHERE entry IN (SELECT id FROM entries WHERE file = ?)", arguments: [name])
        try db.execute(sql: "DELETE FROM entries WHERE file = ?", arguments: [name])
        try db.execute(sql: "DELETE FROM files WHERE name = ?", arguments: [name])
    }

    func setSummary(_ text: String?, for day: Day) throws {
        try database.write { db in
            if let text {
                try db.execute(sql: "INSERT OR REPLACE INTO summaries VALUES (?, ?, ?)", arguments: [day.description, text, Self.hash(text)])
            } else {
                try db.execute(sql: "DELETE FROM summaries WHERE day = ?", arguments: [day.description])
            }
        }
    }

    // MARK: Reading

    func file(of id: String) throws -> String? {
        try database.read { try String.fetchOne($0, sql: "SELECT file FROM entries WHERE id = ?", arguments: [id]) }
    }

    func entry(_ id: String) throws -> Entry? {
        try fetch("WHERE e.id = ?", [id]).first
    }

    func entries(from: Day, to: Day) throws -> [Entry] {
        try fetch("WHERE e.day BETWEEN ? AND ? ORDER BY e.at", [from.description, to.description])
    }

    func search(_ query: String, from: Day?, to: Day?, limit: Int) throws -> (entries: [Entry], allWords: Bool) {
        let words = query.lowercased().split { !$0.isLetter && !$0.isNumber }.map { "\"\($0)\"*" }
        guard !words.isEmpty else { return ([], true) }
        for match in [words.joined(separator: " "), words.joined(separator: " OR ")] {
            let found = try fetch("""
                JOIN chunks c ON c.entry = e.id
                WHERE chunks MATCH ? AND e.day BETWEEN ? AND ?
                ORDER BY bm25(chunks) LIMIT ?
                """, [match, Self.start(from), Self.end(to), limit])
            if !found.isEmpty || words.count == 1 { return (found, !match.contains(" OR ")) }
        }
        return ([], false)
    }

    func projectCounts() throws -> [(name: String, notes: Int)] {
        try database.read { db in
            try Row.fetchAll(db, sql: """
                SELECT project, COUNT(*) AS notes FROM entries WHERE project IS NOT NULL AND project != ''
                GROUP BY project ORDER BY notes DESC, MIN(at)
                """).map { ($0["project"], $0["notes"]) }
        }
    }

    func filesWithProject(_ name: String) throws -> [String: Set<String>] {
        try database.read { db in
            try Row.fetchAll(db, sql: "SELECT file, id FROM entries WHERE project = ? COLLATE NOCASE", arguments: [name])
                .reduce(into: [:]) { files, row in files[row["file"] as String, default: []].insert(row["id"]) }
        }
    }

    func files(of ids: [String]) throws -> [String: Set<String>] {
        try database.read { db in
            var files: [String: Set<String>] = [:]
            for id in Set(ids) {
                if let file = try String.fetchOne(db, sql: "SELECT file FROM entries WHERE id = ?", arguments: [id]) { files[file, default: []].insert(id) }
            }
            return files
        }
    }

    func withReminders() throws -> [Entry] {
        try fetch("WHERE e.reminder IS NOT NULL ORDER BY e.at", [])
    }

    // MARK: Meaning

    func unembedded(model: String, limit: Int) throws -> [(hash: String, text: String)] {
        try database.read { db in
            try Row.fetchAll(db, sql: """
                SELECT hash, MIN(text) AS text FROM (SELECT hash, text FROM entries UNION ALL SELECT hash, text FROM summaries)
                WHERE hash NOT IN (SELECT hash FROM vectors WHERE model = ?) GROUP BY hash LIMIT ?
                """, arguments: [model, limit]).map { ($0["hash"], $0["text"]) }
        }
    }

    func store(_ vectors: [(hash: String, vector: [Float])], model: String) throws {
        try database.write { db in
            for (hash, vector) in vectors {
                let blob = vector.withUnsafeBufferPointer { Data(buffer: $0) }
                try db.execute(sql: "INSERT OR REPLACE INTO vectors VALUES (?, ?, ?)", arguments: [hash, model, blob])
            }
        }
    }

    func pruneVectors(keeping model: String) throws {
        try database.write { db in
            try db.execute(sql: """
                DELETE FROM vectors WHERE model != ? OR hash NOT IN (SELECT hash FROM entries UNION SELECT hash FROM summaries)
                """, arguments: [model])
        }
    }

    func vectors(model: String) throws -> [[Float]] {
        try database.read { db in
            try Data.fetchAll(db, sql: "SELECT vector FROM vectors WHERE model = ?", arguments: [model]).map(Self.vector)
        }
    }

    func vectorCount(model: String? = nil) throws -> Int {
        try database.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM vectors WHERE ? IS NULL OR model = ?", arguments: [model, model]) ?? 0
        }
    }

    func embedded(model: String, from: Day?, to: Day?) throws -> [(found: Found, vector: [Float])] {
        try database.read { db in
            let range: StatementArguments = [model, Self.start(from), Self.end(to)]
            let notes = try Row.fetchAll(db, sql: """
                SELECT e.*, v.vector
                FROM entries e JOIN vectors v ON v.hash = e.hash AND v.model = ?
                WHERE e.day BETWEEN ? AND ?
                """, arguments: range).map { (Found.note(Self.entry($0)), Self.vector($0["vector"])) }
            let summaries = try Row.fetchAll(db, sql: """
                SELECT s.day, s.text, v.vector FROM summaries s JOIN vectors v ON v.hash = s.hash AND v.model = ?
                WHERE s.day BETWEEN ? AND ?
                """, arguments: range).compactMap { row -> (Found, [Float])? in
                guard let day = Day(row["day"] as String) else { return nil }
                return (Found.summary(day, row["text"]), Self.vector(row["vector"]))
            }
            return notes + summaries
        }
    }

    private static func vector(_ blob: Data) -> [Float] {
        [Float](unsafeUninitializedCapacity: blob.count / MemoryLayout<Float>.size) { buffer, count in
            count = blob.copyBytes(to: buffer) / MemoryLayout<Float>.size
        }
    }

    private static func hash(_ text: String) -> String {
        SHA256.hash(data: Data(text.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    private func fetch(_ rest: String, _ arguments: StatementArguments) throws -> [Entry] {
        try database.read { db in
            try Row.fetchAll(db, sql: """
                SELECT e.* FROM entries e
                \(rest)
                """, arguments: arguments).map(Self.entry)
        }
    }

    private static func entry(_ row: Row) -> Entry {
        let link = (row["link"] as String?).flatMap(URL.init(string:))
        return Entry(
            id: row["id"],
            at: Date(timeIntervalSinceReferenceDate: row["at"]),
            text: row["text"],
            source: NoteSource.reading(row["source"], link: link, path: nil),
            link: link,
            project: row["project"],
            reminder: row["reminder"],
            isLearned: row["learned"]
        )
    }

    private static func start(_ day: Day?) -> String { day?.description ?? "0000-00-00" }
    private static func end(_ day: Day?) -> String { day?.description ?? "9999-99-99" }
}
