import Foundation
import SQLite3

/// Messages' own database, opened read-only. Reading it needs Full Disk Access.
final class MessagesDatabase {
    struct Failure: LocalizedError {
        var message: String
        var errorDescription: String? { "Couldn't read Messages: \(message)" }
    }

    struct Row {
        fileprivate let statement: OpaquePointer

        func int(_ column: Int32) -> Int64 { sqlite3_column_int64(statement, column) }

        func text(_ column: Int32) -> String? {
            sqlite3_column_text(statement, column).map { String(cString: $0) }
        }

        func data(_ column: Int32) -> Data? {
            guard let bytes = sqlite3_column_blob(statement, column) else { return nil }
            return Data(bytes: bytes, count: Int(sqlite3_column_bytes(statement, column)))
        }
    }

    static let file = URL.homeDirectory.appending(path: "Library/Messages/chat.db")
    private let connection: OpaquePointer

    init(file: URL = MessagesDatabase.file) throws {
        var connection: OpaquePointer?
        let opened = sqlite3_open_v2("file:\(file.path)?mode=ro", &connection, SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nil)
        guard opened == SQLITE_OK, let connection else {
            sqlite3_close(connection)
            throw opened == SQLITE_CANTOPEN || opened == SQLITE_AUTH || opened == SQLITE_PERM
                ? Messages.Failure.noFullDiskAccess : Failure(message: "error \(opened)")
        }
        self.connection = connection
        sqlite3_busy_timeout(connection, 2_000)
        // Without Full Disk Access, opening can succeed and the first read fails.
        do {
            try query("SELECT 1 FROM message LIMIT 1") { _ in }
        } catch {
            sqlite3_close(connection)
            throw Messages.Failure.noFullDiskAccess
        }
    }

    deinit {
        sqlite3_close(connection)
    }

    func query(_ sql: String, _ values: [Int64] = [], each row: (Row) -> Void) throws {
        var statement: OpaquePointer?
        guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK, let statement else {
            throw Failure(message: String(cString: sqlite3_errmsg(connection)))
        }
        defer { sqlite3_finalize(statement) }
        for (index, value) in values.enumerated() {
            sqlite3_bind_int64(statement, Int32(index + 1), value)
        }
        while true {
            switch sqlite3_step(statement) {
            case SQLITE_ROW: row(Row(statement: statement))
            case SQLITE_DONE: return
            default: throw Failure(message: String(cString: sqlite3_errmsg(connection)))
            }
        }
    }
}
