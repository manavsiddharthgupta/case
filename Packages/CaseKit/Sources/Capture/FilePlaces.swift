import CaseCore
import CryptoKit
import Foundation
import Hands

/// Where each file Case noted is now. A note keeps the path the file had when it was noted; this keeps, for each
/// note, a bookmark to the file, which macOS follows through moves and renames on the same disk, and the file's
/// fingerprint, so a file found later by its name is taken only when it's the very same file.
public actor FilePlaces {
    public enum Place: Equatable, Sendable {
        /// Where the note says, as it was noted.
        case there(URL)
        /// The same file, somewhere else now.
        case moved(URL)
        /// The file Case followed reads differently now: edited, or replaced by a newer one with the same name.
        case changed(URL)
        /// Deleted, in the Trash, or nowhere Case can find it.
        case gone
    }

    struct Saved: Codable, Equatable {
        var fingerprint: String
        var bookmark: Data?
    }

    /// Files with this name anywhere Case searches.
    public typealias Search = @Sendable (_ name: String) async -> [URL]

    private let url: URL?
    private let ledger: URL?
    private let search: Search
    /// By note id.
    private var saved: [String: Saved]

    public init(url: URL? = Paths.filePlaces, ledger: URL? = Paths.capture, search: @escaping Search = FilePlaces.spotlight) {
        self.url = url
        self.ledger = ledger
        self.search = search
        saved = url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([String: Saved].self, from: $0) } ?? [:]
    }

    // MARK: Remembering

    /// Called when a file is noted, while it's still where the note says.
    func remember(_ file: URL, fingerprint: String, notes: [String]) {
        for note in notes {
            saved[note] = Saved(fingerprint: fingerprint, bookmark: Self.bookmark(file))
        }
        save()
    }

    func forget(_ notes: [String]) {
        for note in notes { saved[note] = nil }
        save()
    }

    // MARK: Finding

    /// Where the file behind a note is now. `noted` is the path the note gives.
    public func find(note: String, noted: URL) async -> Place {
        let noted = noted.standardizedFileURL
        guard let fingerprint = fingerprint(of: note) else {
            // Nothing to check a file against, so only where the note says counts.
            return Self.exists(noted) ? .there(noted) : .gone
        }
        if Self.exists(noted), Fingerprint.of(noted) == fingerprint { return .there(noted) }

        if let bookmarked = bookmarked(note), bookmarked != noted {
            refresh(note, to: bookmarked, fingerprint: fingerprint)
            return Fingerprint.of(bookmarked) == fingerprint ? .moved(bookmarked) : .changed(bookmarked)
        }
        for candidate in await search(noted.lastPathComponent).map(\.standardizedFileURL)
        where candidate != noted && Self.exists(candidate) && Fingerprint.of(candidate) == fingerprint {
            refresh(note, to: candidate, fingerprint: fingerprint)
            return .moved(candidate)
        }
        return Self.exists(noted) ? .changed(noted) : .gone
    }

    /// The note's own fingerprint; for a note from before bookmarks were kept, the one Capture's ledger has for it.
    private func fingerprint(of note: String) -> String? {
        if let fingerprint = saved[note]?.fingerprint { return fingerprint }
        let files = LedgerFile(url: ledger).load(now: .now).files
        return files.first { _, outcome in
            if case .saved(let notes) = outcome { notes.contains(note) } else { false }
        }?.key
    }

    private func bookmarked(_ note: String) -> URL? {
        guard let data = saved[note]?.bookmark else { return nil }
        var isStale = false
        let url = try? URL(resolvingBookmarkData: data, options: [.withoutUI, .withoutMounting], relativeTo: nil, bookmarkDataIsStale: &isStale)
        return url.map(\.standardizedFileURL).flatMap { Self.exists($0) ? $0 : nil }
    }

    /// A file found somewhere new gets a fresh bookmark there, so the next look starts from where it is.
    private func refresh(_ note: String, to file: URL, fingerprint: String) {
        saved[note] = Saved(fingerprint: fingerprint, bookmark: Self.bookmark(file) ?? saved[note]?.bookmark)
        save()
    }

    // MARK: Helpers

    /// A file in the Trash was thrown away, so it doesn't count as found.
    private static func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path) && !url.pathComponents.contains(".Trash")
    }

    private static func bookmark(_ file: URL) -> Data? {
        try? file.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    private func save() {
        guard let url, let data = try? JSONEncoder().encode(saved) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: url, options: .atomic)
    }

    public static let spotlight: Search = { name in
        await FileSearch.run(FileSearch.Request(text: name), limit: 50).files.map(\.url).filter { $0.lastPathComponent == name }
    }
}

/// A file's contents in short: two files with the same fingerprint are the same file, whatever they're called.
enum Fingerprint {
    static func of(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}
