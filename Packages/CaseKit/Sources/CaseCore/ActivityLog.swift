import Foundation
import Synchronization

public enum ActivityLog {
    public static let folder = Paths.support.appending(path: "activity", directoryHint: .isDirectory)
    public static let legacy = [Paths.support.appending(path: "activity.old.jsonl"), Paths.support.appending(path: "activity.jsonl")]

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
    private static let isTesting = NSClassFromString("XCTestCase") != nil

    public static func beginTurn(_ turn: Turn) {
        answering.withLock { $0 = turn }
    }

    public static func endTurn() {
        answering.withLock { $0 = nil }
    }

    public static var currentTurn: Turn? {
        answering.withLock { $0 }
    }

    public static func record(_ event: String, _ details: [String: JSON]) {
        write(entry(event, details, turn: nil, at: .now))
    }

    public static func record(_ event: String, _ details: [String: JSON], in turn: Turn) {
        write(entry(event, details, turn: turn, at: .now))
    }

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

    static func monthFile(for date: Date, in folder: URL, calendar: Calendar) -> URL {
        let parts = calendar.dateComponents([.year, .month], from: date)
        return folder.appending(path: String(format: "%04d-%02d.jsonl", parts.year ?? 0, parts.month ?? 0))
    }

    public static func files(in folder: URL = folder, legacy: [URL] = legacy) -> [URL] {
        let months = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "jsonl" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        return legacy.filter { FileManager.default.fileExists(atPath: $0.path) } + months
    }

    public static func entries(in files: [URL]) -> [[String: JSON]] {
        files.flatMap { file -> [[String: JSON]] in
            guard let data = try? Data(contentsOf: file) else { return [] }
            return data.split(separator: 0x0A).compactMap { try? JSON(data: Data($0)).object }
        }
    }

    public static func flush() {
        queue.sync {}
    }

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
