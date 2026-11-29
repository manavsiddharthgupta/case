import Foundation

/// What Case did, kept on this Mac only: each question, every tool Claude called with what it got back,
/// and each answer. One JSON line each in `activity.jsonl`, so "what did Case search or read?" always has
/// an answer. Past 5 MB the file starts over, keeping the previous one as `activity.old.jsonl`.
public enum ActivityLog {
    public static let file = Paths.support.appending(path: "activity.jsonl")
    private static let previous = Paths.support.appending(path: "activity.old.jsonl")
    private static let largest = 5_000_000
    private static let queue = DispatchQueue(label: "case.activity")
    /// Tests run Case's tools for real, on made-up notes. That isn't the user's activity, so it isn't kept.
    private static let isTesting = NSClassFromString("XCTestCase") != nil

    public static func record(_ event: String, _ details: [String: JSON]) {
        guard !isTesting else { return }
        let entry = details.merging(["at": .string(Date.now.ISO8601Format()), "event": .string(event)]) { $1 }
        guard let line = try? JSON.object(entry).data() else { return }
        queue.async { append(line + [0x0A]) }
    }

    private static func append(_ line: Data) {
        let fileManager = FileManager.default
        try? fileManager.createDirectory(at: Paths.support, withIntermediateDirectories: true)
        if let size = try? fileManager.attributesOfItem(atPath: file.path)[.size] as? Int, size > largest {
            try? fileManager.removeItem(at: previous)
            try? fileManager.moveItem(at: file, to: previous)
        }
        guard let handle = try? FileHandle(forWritingTo: file) else {
            try? line.write(to: file)
            return
        }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: line)
    }
}
