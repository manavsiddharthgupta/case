import CryptoKit
import Foundation
import GRDB

/// The SQLite index over the note files: entries, their records, day summaries, keyword search, and each
/// text's meaning fingerprint. It holds nothing the files can't give back, so it's thrown away and rebuilt
/// whenever its layout changes.
final class NotesIndex: Sendable {
    private let database: DatabaseQueue

    /// Nil keeps it in memory, for tests.
    init(file: URL?) throws {
        if let file {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            database = try DatabaseQueue(path: file.path)
        } else {
            database = try DatabaseQueue()
        }
        var migrator = DatabaseMigrator()
        migrator.eraseDatabaseOnSchemaChange = true
        migrator.registerMigration("v1") { db in
            try db.execute(sql: """
                CREATE TABLE files (name TEXT PRIMARY KEY, modified REAL NOT NULL);
                CREATE TABLE entries (
                    id TEXT PRIMARY KEY, file TEXT NOT NULL, at REAL NOT NULL, day TEXT NOT NULL,
                    text TEXT NOT NULL, source TEXT, hash TEXT NOT NULL,
                    file_path TEXT, file_from TEXT, file_to TEXT, link TEXT);
                CREATE INDEX entries_day ON entries(day);
                CREATE TABLE records (
                    id TEXT PRIMARY KEY REFERENCES entries(id) ON DELETE CASCADE,
                    kind TEXT NOT NULL, noted TEXT NOT NULL, happens TEXT,
                    amount TEXT, currency TEXT, merchant TEXT, category TEXT);
                CREATE VIRTUAL TABLE chunks USING fts5(text, entry UNINDEXED, tokenize = 'unicode61 remove_diacritics 2');
                CREATE TABLE summaries (day TEXT PRIMARY KEY, text TEXT NOT NULL, hash TEXT NOT NULL);
                -- Keyed by the text, not the note, so a vector outlives reindexing and is shared by equal texts.
                CREATE TABLE vectors (hash TEXT PRIMARY KEY, model TEXT NOT NULL, vector BLOB NOT NULL);
                """)
        }
        try migrator.migrate(database)
    }

    // MARK: Files

    /// Each file's modified date when it was last indexed.
    func indexed() throws -> [String: Date] {
        try database.read { db in
            try Row.fetchAll(db, sql: "SELECT name, modified FROM files").reduce(into: [:]) { files, row in
                files[row["name"]] = Date(timeIntervalSinceReferenceDate: row["modified"])
            }
        }
    }

    /// Swaps a file's old entries for what it holds now.
    func replace(_ name: String, modified: Date, with entries: [Entry], calendar: Calendar) throws {
        try database.write { db in
            try remove(name, in: db)
            try db.execute(sql: "INSERT INTO files VALUES (?, ?)", arguments: [name, modified.timeIntervalSinceReferenceDate])
            for entry in entries { try insert(entry, file: name, calendar: calendar, in: db) }
        }
    }

    /// One more entry at the end of a file the index already matches, without going over the rest again.
    func append(_ entry: Entry, to name: String, modified: Date, calendar: Calendar) throws {
        try database.write { db in
            try db.execute(sql: "INSERT OR REPLACE INTO files VALUES (?, ?)", arguments: [name, modified.timeIntervalSinceReferenceDate])
            try insert(entry, file: name, calendar: calendar, in: db)
        }
    }

    private func insert(_ entry: Entry, file name: String, calendar: Calendar, in db: Database) throws {
        let day = Day(entry.at, in: calendar).description
        try db.execute(sql: "INSERT OR REPLACE INTO entries VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)", arguments: [
            entry.id, name, entry.at.timeIntervalSinceReferenceDate, day, entry.text, entry.source, Self.hash(entry.text),
            entry.file?.path, entry.file?.covers?.lowerBound.description, entry.file?.covers?.upperBound.description,
            entry.link?.absoluteString,
        ])
        try db.execute(sql: "INSERT INTO chunks VALUES (?, ?)", arguments: [entry.text, entry.id])
        if let record = entry.record {
            try db.execute(sql: "INSERT OR REPLACE INTO records VALUES (?, ?, ?, ?, ?, ?, ?, ?)", arguments: [
                entry.id, record.kind, day, record.happens?.description, record.storedAmount,
                record.currency, record.merchant, record.category,
            ])
        }
    }

    func remove(_ name: String) throws {
        try database.write { try remove(name, in: $0) }
    }

    private func remove(_ name: String, in db: Database) throws {
        try db.execute(sql: "DELETE FROM chunks WHERE entry IN (SELECT id FROM entries WHERE file = ?)", arguments: [name])
        try db.execute(sql: "DELETE FROM entries WHERE file = ?", arguments: [name])
        try db.execute(sql: "DELETE FROM files WHERE name = ?", arguments: [name])
    }

    /// A day's summary, or nil to take it out.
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

    /// Notes about files, for days they cover or, when a file covers no days, the day it was noted.
    func filed(from: Day?, to: Day?) throws -> [Entry] {
        try fetch("""
            WHERE e.file_path IS NOT NULL
              AND (e.file_from <= ? AND e.file_to >= ? OR e.file_from IS NULL AND e.day BETWEEN ? AND ?)
            ORDER BY COALESCE(e.file_from, e.day), e.at
            """, [Self.end(to), Self.start(from), Self.start(from), Self.end(to)])
    }

    func entries(from: Day, to: Day) throws -> [Entry] {
        try fetch("WHERE e.day BETWEEN ? AND ? ORDER BY e.at", [from.description, to.description])
    }

    /// Best matches first. Every word must match; if nothing does, any word will, and `allWords` is false.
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

    func records(_ filter: RecordFilter, limit: Int) throws -> [Entry] {
        let date = filter.byHappening ? "COALESCE(r.happens, r.noted)" : "r.noted"
        var conditions = ["\(date) BETWEEN ? AND ?"]
        var values: [(any DatabaseValueConvertible)?] = [Self.start(filter.from), Self.end(filter.to)]
        for (column, value) in [("r.kind", filter.kind), ("r.category", filter.category)] {
            guard let value else { continue }
            conditions.append("\(column) = ? COLLATE NOCASE")
            values.append(value)
        }
        if let merchant = filter.merchant {
            conditions.append("r.merchant LIKE ?")
            values.append("%\(merchant)%")
        }
        values.append(limit)
        return try fetch("WHERE \(conditions.joined(separator: " AND ")) ORDER BY \(date), e.at LIMIT ?", StatementArguments(values))
    }

    // MARK: Meaning

    /// Notes and summaries with no vector from this model yet.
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

    /// Drops vectors from another model, and ones whose text is gone.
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

    /// From one model, or from all of them.
    func vectorCount(model: String? = nil) throws -> Int {
        try database.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM vectors WHERE ? IS NULL OR model = ?", arguments: [model, model]) ?? 0
        }
    }

    /// Every note and summary in the range that has a vector from this model, with its vector.
    func embedded(model: String, from: Day?, to: Day?) throws -> [(found: Found, vector: [Float])] {
        try database.read { db in
            let range: StatementArguments = [model, Self.start(from), Self.end(to)]
            let notes = try Row.fetchAll(db, sql: """
                SELECT e.*, r.kind, r.happens, r.amount, r.currency, r.merchant, r.category, v.vector
                FROM entries e JOIN vectors v ON v.hash = e.hash AND v.model = ? LEFT JOIN records r ON r.id = e.id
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

    /// Copied out byte by byte, since SQLite doesn't promise the blob is aligned for floats.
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
                SELECT e.*, r.kind, r.happens, r.amount, r.currency, r.merchant, r.category
                FROM entries e LEFT JOIN records r ON r.id = e.id
                \(rest)
                """, arguments: arguments).map(Self.entry)
        }
    }

    private static func entry(_ row: Row) -> Entry {
        Entry(
            id: row["id"],
            at: Date(timeIntervalSinceReferenceDate: row["at"]),
            text: row["text"],
            record: Record(storedKind: row["kind"], happens: row["happens"], amount: row["amount"],
                           currency: row["currency"], merchant: row["merchant"], category: row["category"]),
            source: row["source"],
            file: (row["file_path"] as String?).map { NoteFile(path: $0, covers: NoteFile.covering(from: row["file_from"], to: row["file_to"])) },
            link: (row["link"] as String?).flatMap(URL.init(string:))
        )
    }

    /// A missing end of a date range reaches as far as any note.
    private static func start(_ day: Day?) -> String { day?.description ?? "0000-00-00" }
    private static func end(_ day: Day?) -> String { day?.description ?? "9999-99-99" }
}
