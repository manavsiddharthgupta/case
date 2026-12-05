import CaseCore
import CryptoKit
import Foundation
import Hands

public actor FilePlaces {
    public enum Place: Equatable, Sendable {
        case there(URL)
        case moved(URL)
        case changed(URL)
        case gone
    }

    struct Saved: Codable, Equatable {
        var fingerprint: String
        var bookmark: Data?
    }

    public typealias Search = @Sendable (_ name: String) async -> [URL]

    private let url: URL?
    private let ledger: URL?
    private let search: Search
    private var saved: [String: Saved]

    public init(url: URL? = Paths.filePlaces, ledger: URL? = Paths.capture, search: @escaping Search = FilePlaces.spotlight) {
        self.url = url
        self.ledger = ledger
        self.search = search
        saved = url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([String: Saved].self, from: $0) } ?? [:]
    }

    // MARK: Remembering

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

    public func find(note: String, noted: URL) async -> Place {
        let noted = noted.standardizedFileURL
        guard let fingerprint = fingerprint(of: note) else {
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

    private func refresh(_ note: String, to file: URL, fingerprint: String) {
        saved[note] = Saved(fingerprint: fingerprint, bookmark: Self.bookmark(file) ?? saved[note]?.bookmark)
        save()
    }

    // MARK: Helpers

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

enum Fingerprint {
    static func of(_ url: URL) -> String? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { return nil }
        return SHA256.hash(data: data).prefix(16).map { String(format: "%02x", $0) }.joined()
    }
}
