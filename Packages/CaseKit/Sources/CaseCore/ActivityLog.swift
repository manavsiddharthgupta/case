import Foundation
import Synchronization

/// What Case did, kept on this Mac only and never thrown away: each question and where it came from, every tool
/// Claude called with all it sent and got back, each answer, and how each chat ended. One JSON line each, in a
/// file per month (`activity/2026-12.jsonl`). It's also the chat history: what's said in a chat carries the
/// chat's id and its question's id, so the window can show and continue any chat. Callers hide secrets first.
public enum ActivityLog {
    public static let folder = Paths.support.appending(path: "activity", directoryHint: .isDirectory)
    /// From before monthly files: one file that started over past 5 MB. Left as it was and still read.
    public static let legacy = [Paths.support.appending(path: "activity.old.jsonl"), Paths.support.appending(path: "activity.jsonl")]

    /// The chat and question being answered, which tool calls belong to.
    public struct Turn: Sendable, Equatable {
        public var chat: String
        public var turn: String

        public init(chat: String, turn: String) {
            self.chat = chat
            self.turn = turn
        }
    }

    private static let queue = DispatchQueue(label: "case.activity")
    private static let answering = Mutex<Turn?>(nil)
    /// Tests run Case's tools for real, on made-up notes. That isn't the user's activity, so it isn't kept.
    private static let isTesting = NSClassFromString("XCTestCase") != nil

    /// From now until `endTurn`, tool calls are kept as part of this question.
    public static func beginTurn(_ turn: Turn) {
        answering.withLock { $0 = turn }
    }

    public static func endTurn() {
        answering.withLock { $0 = nil }
    }

    public static var currentTurn: Turn? {
        answering.withLock { $0 }
    }

    /// Something that isn't part of a chat, like a download read or a reminder shown.
    public static func record(_ event: String, _ details: [String: JSON]) {
        write(entry(event, details, turn: nil, at: .now))
    }

    /// Part of a chat: a question, its answer, or how the chat ended.
    public static func record(_ event: String, _ details: [String: JSON], in turn: Turn) {
        write(entry(event, details, turn: turn, at: .now))
    }

    /// A tool call, kept with the question being answered, if there is one.
    public static func recordInCurrentTurn(_ event: String, _ details: [String: JSON]) {
        write(entry(event, details, turn: currentTurn, at: .now))
    }

    static func entry(_ event: String, _ details: [String: JSON], turn: Turn?, at date: Date) -> [String: JSON] {
        var entry = details
        entry["at"] = .string(date.ISO8601Format())
        entry["event"] = .string(event)
        if let turn {
            entry["chat"] = .string(turn.chat)
            entry["turn"] = .string(turn.turn)
        }
        return entry
    }

    private static func write(_ entry: [String: JSON]) {
        guard !isTesting else { return }
        queue.async { append(entry, to: folder, calendar: .current) }
    }

    /// Adds one line to the month's file, making the folder if it isn't there.
    static func append(_ entry: [String: JSON], to folder: URL, calendar: Calendar) {
        guard let line = try? JSON.object(entry).data() else { return }
        let date = entry["at"]?.string.flatMap { try? Date($0, strategy: .iso8601) } ?? .now
        let file = monthFile(for: date, in: folder, calendar: calendar)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let handle = try? FileHandle(forWritingTo: file) else {
            try? (line + [0x0A]).write(to: file)
            return
        }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: line + [0x0A])
    }

    /// "2026-12.jsonl", by the month on this Mac's calendar.
    static func monthFile(for date: Date, in folder: URL, calendar: Calendar) -> URL {
        let parts = calendar.dateComponents([.year, .month], from: date)
        return folder.appending(path: String(format: "%04d-%02d.jsonl", parts.year ?? 0, parts.month ?? 0))
    }

    /// Every file of the log, oldest first: the old single file, then each month.
    public static func files(in folder: URL = folder, legacy: [URL] = legacy) -> [URL] {
        let months = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "jsonl" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        return legacy.filter { FileManager.default.fileExists(atPath: $0.path) } + months
    }

    /// Every entry, oldest first. Lines that can't be read are skipped.
    public static func entries(in files: [URL]) -> [[String: JSON]] {
        files.flatMap { file -> [[String: JSON]] in
            guard let data = try? Data(contentsOf: file) else { return [] }
            return data.split(separator: 0x0A).compactMap { try? JSON(data: Data($0)).object }
        }
    }

    /// Waits for every line recorded so far to reach the disk.
    public static func flush() {
        queue.sync {}
    }

    /// Rewrites each file without the entries `drop` picks. The rest stays exactly as it was, line for line.
    public static func remove(in files: [URL], where drop: ([String: JSON]) -> Bool) throws {
        try queue.sync {
            for file in files {
                guard let data = try? Data(contentsOf: file) else { continue }
                let lines = data.split(separator: 0x0A, omittingEmptySubsequences: false)
                let kept = lines.filter { line in
                    guard let entry = try? JSON(data: Data(line)).object else { return true }
                    return !drop(entry)
                }
                guard kept.count != lines.count else { continue }
                try Data(kept.joined(separator: [0x0A])).write(to: file, options: .atomic)
            }
        }
    }
}
