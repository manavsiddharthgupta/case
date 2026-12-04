import CaseCore
import Foundation
import Hands
import Notes
import Safety
import UniformTypeIdentifiers

/// Reads new files in Downloads and notes what's worth remembering: bills and tickets as records, statements,
/// papers and manuals as notes. Claude decides which, from the first pages, read on the Mac with bank account,
/// card and social security numbers hidden. No copy of a file is kept: its note says what it is and where it is,
/// and the file itself is read again when a question needs more.
public actor Capturer {
    /// What the notch should hear about.
    public enum Event: Sendable, Equatable {
        case saved(Saved)
        /// A PDF locked with a password.
        case locked(name: String)
    }

    public struct Saved: Sendable, Equatable {
        /// The file's fingerprint, for Undo.
        public var file: String
        public var title: String
        public var label: String
        /// Like "₹6,240.00", when there's an amount.
        public var amount: String?
        /// When the file landed in Downloads; a notice shown much later says so.
        public var arrived: Date
    }

    /// One answer from a small model: the instructions, then the file.
    public typealias Classify = @Sendable (_ instructions: String, _ input: String) async throws -> String

    private static let largest = 20_000_000
    /// Enough to say what a file is; the rest is read when a question needs it.
    private static let pagesRead = 5
    /// A file written to this recently may still be growing, so it's looked at again a little later.
    private static let settleTime: TimeInterval = 2

    private let folder: URL
    private let notes: NotesStore
    private let classify: Classify
    private let concurrency: Int
    private let now: @Sendable () -> Date
    private let ledgerFile: LedgerFile
    private let places: FilePlaces?
    private var ledger: Ledger
    private var events: @Sendable (Event) -> Void = { _ in }

    private var scanning: Task<Void, Never>?
    private var queued: Task<Void, Never>?
    private var inFlight: Set<String> = []

    public init(folder: URL = Paths.downloads, ledger: URL? = Paths.capture, notes: NotesStore, places: FilePlaces? = nil,
                concurrency: Int = 2, now: @escaping @Sendable () -> Date = { .now }, classify: @escaping Classify) {
        self.folder = folder
        self.places = places
        self.notes = notes
        self.classify = classify
        self.concurrency = concurrency
        self.now = now
        ledgerFile = LedgerFile(url: ledger)
        self.ledger = ledgerFile.load(now: now())
        ledgerFile.save(self.ledger)
    }

    public func onEvent(_ handle: @escaping @Sendable (Event) -> Void) {
        events = handle
    }

    // MARK: Pausing

    /// Reading is paused from the menu. It stays paused across restarts, until it's resumed.
    public var isPaused: Bool { ledger.pausedSince != nil }
    var pausedSinceForTesting: Date? { ledger.pausedSince }
    var pastPausesForTesting: [DateInterval] { ledger.pauses ?? [] }

    /// Stops reading new files. One being read now still finishes.
    public func pause() {
        guard ledger.pausedSince == nil else { return }
        ledger.pausedSince = now()
        ledgerFile.save(ledger)
    }

    /// Reads new files again. What arrived while paused is left alone; files from before that Claude couldn't be
    /// reached about are still tried again.
    public func resume() {
        guard let start = ledger.pausedSince else { return }
        ledger.pauses = (ledger.pauses ?? []) + [DateInterval(start: start, end: max(start, now()))]
        ledger.pausedSince = nil
        ledgerFile.save(ledger)
    }

    // MARK: Looking

    /// Looks at Downloads and reads whatever's new. Calls that arrive while it's busy share one more look.
    public func scan() async {
        if let queued { return await queued.value }
        let previous = scanning
        let run = Task {
            await previous?.value
            queued = nil
            await look()
        }
        queued = run
        scanning = run
        await run.value
    }

    private func look() async {
        guard !isPaused else { return }
        let (ready, settling) = candidates()
        await withTaskGroup(of: Void.self) { group in
            var waiting = ready[...]
            for _ in 0 ..< concurrency {
                guard let url = waiting.popFirst() else { break }
                group.addTask { await self.read(url) }
            }
            while await group.next() != nil {
                guard let url = waiting.popFirst() else { continue }
                group.addTask { await self.read(url) }
            }
        }
        if settling {
            Task {
                try? await Task.sleep(for: .seconds(Self.settleTime + 1))
                await scan()
            }
        }
    }

    /// Finished files of a kind Case reads that arrived since Capture first ran, and whether any are still being written.
    private func candidates() -> (ready: [URL], settling: Bool) {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .addedToDirectoryDateKey, .creationDateKey,
                                      .contentModificationDateKey, .contentTypeKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
        var ready: [(URL, Date)] = []
        var settling = false
        for url in urls where !Downloads.isUnfinished(url.lastPathComponent) {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true,
                  let size = values.fileSize, (1 ... Self.largest).contains(size),
                  let arrived = values.addedToDirectoryDate ?? values.creationDate, arrived >= ledger.since, !ledger.wasPaused(at: arrived),
                  let type = values.contentType, Self.isReadable(type) else { continue }
            if let changed = values.contentModificationDate, now().timeIntervalSince(changed) < Self.settleTime {
                settling = true
            } else {
                ready.append((url, arrived))
            }
        }
        return (ready.sorted { $0.1 < $1.1 }.map(\.0), settling)
    }

    private static func isReadable(_ type: UTType) -> Bool {
        [.pdf, .image, .plainText, .commaSeparatedText, .emailMessage, .rtf, .html].contains(where: type.conforms)
            || ["com.microsoft.word.doc", "org.openxmlformats.wordprocessingml.document"].contains(type.identifier)
    }

    // MARK: Reading

    private func read(_ url: URL) async {
        guard let file = Fingerprint.of(url), !inFlight.contains(file), ledger.files[file]?.isSettled != true else { return }
        inFlight.insert(file)
        defer { inFlight.remove(file) }

        let name = url.lastPathComponent
        let text: String
        do {
            text = try await Files.text(of: url, pages: Self.pagesRead)
        } catch Files.ReadError.locked {
            record(file, .locked)
            return events(.locked(name: name))
        } catch {
            return record(file, .unreadable)
        }
        let hidden = IDNumbers.hiding(in: Redaction.hidingSecrets(in: text).text)
        let today = Day(now(), in: notes.calendar)
        let answer = try? await classify(Finding.instructions(today: today, calendar: notes.calendar), Finding.input(name: name, text: hidden))
        guard let finding = answer.flatMap(Finding.init(answer:)) else { return failed(file) }
        await save(finding, from: url, file: file)
    }

    private func save(_ finding: Finding, from url: URL, file: String) async {
        let arrived = (try? url.resourceValues(forKeys: [.addedToDirectoryDateKey]).addedToDirectoryDate) ?? now()
        let record: Record?
        switch finding.save {
        case .nothing: return self.record(file, .nothing)
        case .note: record = nil
        case .record(let found): record = found
        }
        let noted = NoteFile(path: Self.shortPath(url), covers: finding.covers)
        guard let entry = try? await notes.add(finding.line, record: record, source: "Downloads — \(url.lastPathComponent)", file: noted) else {
            return failed(file)
        }
        self.record(file, .saved(notes: [entry.id]))
        await places?.remember(url, fingerprint: file, notes: [entry.id])
        events(.saved(Saved(file: file, title: finding.title, label: finding.label, amount: record.flatMap(Self.money), arrived: arrived)))
    }

    // MARK: Undo

    /// Undo: the note goes, and the file is never read again.
    public func undo(_ files: [String]) async {
        for file in files {
            if case .saved(let ids) = ledger.files[file] {
                for id in ids { _ = try? await notes.remove(id) }
                await places?.forget(ids)
            }
            record(file, .undone)
        }
    }

    // MARK: Helpers

    private func record(_ file: String, _ outcome: Ledger.Outcome) {
        ledger.files[file] = outcome
        ledgerFile.save(ledger)
    }

    /// One more try that didn't work out; after `Ledger.mostTries` the file is left alone.
    private func failed(_ file: String) {
        guard case .failed(let tries) = ledger.files[file] else { return record(file, .failed(tries: 1)) }
        record(file, .failed(tries: tries + 1))
    }

    /// "₹6,240" or "₹649.50", for the notch.
    private static func money(_ record: Record) -> String? {
        guard let amount = record.amount else { return nil }
        guard let currency = record.currency else { return "\(amount)" }
        return amount.formatted(.currency(code: currency).precision(.fractionLength(0 ... 2)))
    }

    /// What happened to a file, by its contents. For tests.
    func outcome(of url: URL) -> Ledger.Outcome? {
        Fingerprint.of(url).flatMap { ledger.files[$0] }
    }

    /// "~/Downloads/Lease.pdf"
    private static func shortPath(_ url: URL) -> String {
        let home = URL.homeDirectory.path
        return url.path.hasPrefix(home + "/") ? "~" + url.path.dropFirst(home.count) : url.path
    }
}
