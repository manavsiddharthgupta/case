import Foundation

/// What came of every file Capture looked at, by a fingerprint of its contents, so no file is read twice:
/// not after a restart, and not under another name. It's kept apart from the notes index, which can be
/// thrown away and rebuilt at any time.
struct Ledger: Codable {
    enum Outcome: Codable, Equatable {
        /// Saved as these notes.
        case saved(notes: [String])
        /// Read; nothing worth a note.
        case nothing
        /// Saved, then the user pressed Undo. Never read again.
        case undone
        case locked
        case unreadable
        /// Claude couldn't be reached, or answered in a way Case couldn't use. Tried again later.
        case failed(tries: Int)

        /// Nothing more will happen to the file.
        var isSettled: Bool {
            switch self {
            case .failed(let tries): tries >= Ledger.mostTries
            default: true
            }
        }
    }

    static let mostTries = 5

    /// Files that arrived before Capture first ran are left alone.
    var since: Date
    var files: [String: Outcome] = [:]
    /// While reading is paused, from when. Files that arrive then are left alone for good, not read once it resumes.
    var pausedSince: Date?
    /// Earlier pauses, whose files are left alone too.
    var pauses: [DateInterval]?

    /// A file that arrived then came in while reading was paused.
    func wasPaused(at arrived: Date) -> Bool {
        if let pausedSince, arrived >= pausedSince { return true }
        return pauses?.contains { $0.contains(arrived) } == true
    }
}

/// The ledger on disk. A file that can't be read starts over from now, so old downloads still aren't read.
struct LedgerFile {
    let url: URL?

    func load(now: Date) -> Ledger {
        url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode(Ledger.self, from: $0) } ?? Ledger(since: now)
    }

    func save(_ ledger: Ledger) {
        guard let url, let data = try? JSONEncoder().encode(ledger) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }
}
