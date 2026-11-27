import Foundation
import GRDB

/// The SQLite index over the note files: entries, their records, and keyword search. It holds nothing
/// the files don't, so it's thrown away and rebuilt whenever its layout changes.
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
                    text TEXT NOT NULL, source TEXT, temporary INTEGER NOT NULL);
                CREATE INDEX entries_day ON entries(day);
                CREATE TABLE records (
                    id TEXT PRIMARY KEY REFERENCES entries(id) ON DELETE CASCADE,
                    kind TEXT NOT NULL, noted TEXT NOT NULL, happens TEXT,
                    amount TEXT, currency TEXT, merchant TEXT, category TEXT);
                CREATE VIRTUAL TABLE chunks USING fts5(text, entry UNINDEXED, tokenize = 'unicode61 remove_diacritics 2');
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
            for entry in entries {
                let day = Day(entry.at, in: calendar).description
                try db.execute(sql: "INSERT OR REPLACE INTO entries VALUES (?, ?, ?, ?, ?, ?, ?)", arguments: [
                    entry.id, name, entry.at.timeIntervalSinceReferenceDate, day, entry.text, entry.source, entry.isTemporary,
                ])
                try db.execute(sql: "INSERT INTO chunks VALUES (?, ?)", arguments: [entry.text, entry.id])
                if let record = entry.record {
                    try db.execute(sql: "INSERT OR REPLACE INTO records VALUES (?, ?, ?, ?, ?, ?, ?, ?)", arguments: [
                        entry.id, record.kind, day, record.happens?.description, record.storedAmount,
                        record.currency, record.merchant, record.category,
                    ])
                }
            }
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

    /// Best matches first. Every word must match; if nothing does, any word will.
    func search(_ query: String, from: Day?, to: Day?, limit: Int) throws -> [Entry] {
        let words = query.lowercased().split { !$0.isLetter && !$0.isNumber }.map { "\"\($0)\"*" }
        guard !words.isEmpty else { return [] }
        for match in [words.joined(separator: " "), words.joined(separator: " OR ")] {
            let found = try fetch("""
                JOIN chunks c ON c.entry = e.id
                WHERE chunks MATCH ? AND e.day BETWEEN ? AND ?
                ORDER BY bm25(chunks) LIMIT ?
                """, [match, Self.start(from), Self.end(to), limit])
            if !found.isEmpty || words.count == 1 { return found }
        }
        return []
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
            isTemporary: row["temporary"]
        )
    }

    /// A missing end of a date range reaches as far as any note.
    private static func start(_ day: Day?) -> String { day?.description ?? "0000-00-00" }
    private static func end(_ day: Day?) -> String { day?.description ?? "9999-99-99" }
}
