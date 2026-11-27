import CaseCore
import Foundation
import Safety

public struct DayNotes: Sendable, Equatable {
    public var day: Day
    public var entries: [Entry]
    /// Nil until the day's been summed up, and again once its note changes.
    public var summary: String?
}

/// The daily notes: one Markdown file a day, plus one for temporary notes, with the index on top.
/// Every change goes to the file first and the index after; edits made by hand are picked up on the next read.
public actor NotesStore {
    public static let endOfDayHour = 23
    private static let temporaryFile = "for-now.md"

    public nonisolated let calendar: Calendar
    private let folder: URL
    private let index: NotesIndex
    private let now: @Sendable () -> Date
    private var isEndingDay = false

    public init(folder: URL = Paths.notes, index: URL? = Paths.notesIndex, calendar: Calendar = .current,
                now: @escaping @Sendable () -> Date = { .now }) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        self.folder = folder
        self.index = try NotesIndex(file: index)
        self.calendar = calendar
        self.now = now
    }

    public var today: Day { Day(now(), in: calendar) }

    // MARK: Writing

    /// Saves a note. Passwords and keys in it are hidden first.
    @discardableResult
    public func add(_ text: String, record: Record? = nil, source: String? = nil, temporary: Bool = false) throws -> Entry {
        let id = String(UUID().uuidString.lowercased().prefix(8))
        let entry = Entry(id: id, at: now(), text: Self.clean(text), record: record, source: source.map(Self.clean), isTemporary: temporary)
        let name = temporary ? Self.temporaryFile : "\(today).md"
        var file = read(name) ?? (temporary ? "# For now\n\n" : "# \(today.heading(in: calendar))\n\n")
        if !file.hasSuffix("\n") { file += "\n" }
        try write(file + NoteLine.text(of: entry, in: calendar) + "\n", to: name)
        return entry
    }

    /// Takes a note out of its file. Nil when there's no such note.
    public func remove(_ id: String) throws -> Entry? {
        try refresh()
        guard let name = try index.file(of: id), let entry = try index.entry(id), let file = read(name) else { return nil }
        var lines = file.components(separatedBy: "\n")
        guard let line = Self.line(of: id, in: lines, file: name) else { return nil }
        lines.remove(at: line)
        try write(lines.joined(separator: "\n"), to: name)
        return entry
    }

    /// A note Case wrote carries its id; one typed in by hand is known by its line number ("2026-11-27.md-4").
    private static func line(of id: String, in lines: [String], file name: String) -> Int? {
        if let line = lines.firstIndex(where: { $0.contains("\"id\":\"\(id)\"") }) { return line }
        guard id.hasPrefix(name + "-"), let number = Int(id.dropFirst(name.count + 1)), lines.indices.contains(number - 1) else { return nil }
        return number - 1
    }

    // MARK: Reading

    public func search(_ query: String, from: Day? = nil, to: Day? = nil, limit: Int = 20) throws -> [Entry] {
        try refresh()
        return try index.search(query, from: from, to: to, limit: limit)
    }

    public func records(_ filter: RecordFilter, limit: Int = 200) throws -> [Entry] {
        try refresh()
        return try index.records(filter, limit: limit)
    }

    public func days(from: Day, to: Day) throws -> [DayNotes] {
        try refresh()
        let byDay = Dictionary(grouping: try index.entries(from: from, to: to)) { Day($0.at, in: calendar) }
        return byDay.keys.sorted().map { DayNotes(day: $0, entries: byDay[$0]!, summary: summary(of: $0)) }
    }

    // MARK: End of day

    /// The 11 pm job. It's safe to run any number of times: it sums up each finished day that needs it and
    /// clears temporary notes from before the last 11 pm. A summary that fails is tried again next time.
    public func endOfDay(summarize: @Sendable (String) async throws -> String) async {
        guard !isEndingDay else { return }
        isEndingDay = true
        defer { isEndingDay = false }
        let cutoff = lastEndOfDay
        try? clearTemporary(before: cutoff)
        for day in (try? daysToSummarize(before: cutoff)) ?? [] {
            let entries = (try? index.entries(from: day, to: day).filter { !$0.isTemporary }) ?? []
            guard !entries.isEmpty else { continue }
            let note = entries.map { "\($0.at.formatted(date: .omitted, time: .shortened)) · \($0.text)" }.joined(separator: "\n")
            guard let summary = try? await summarize(note), !summary.isEmpty else { continue }
            try? Data(summary.utf8).write(to: folder.appending(path: "\(day).summary.md"), options: .atomic)
        }
    }

    public nonisolated func nextEndOfDay(after date: Date) -> Date {
        let day = Day(date, in: calendar)
        let tonight = day.at(hour: Self.endOfDayHour, in: calendar)
        return date < tonight ? tonight : day.adding(1, in: calendar).at(hour: Self.endOfDayHour, in: calendar)
    }

    private var lastEndOfDay: Date {
        let tonight = today.at(hour: Self.endOfDayHour, in: calendar)
        return now() >= tonight ? tonight : today.adding(-1, in: calendar).at(hour: Self.endOfDayHour, in: calendar)
    }

    private func clearTemporary(before cutoff: Date) throws {
        guard let lines = read(Self.temporaryFile)?.split(separator: "\n") else { return }
        let kept = lines.filter { line in
            NoteLine.entries(in: String(line), day: nil, name: Self.temporaryFile, calendar: calendar).allSatisfy { $0.at >= cutoff }
        }
        guard kept.count < lines.count else { return }
        try write(kept.joined(separator: "\n") + "\n", to: Self.temporaryFile)
    }

    private func daysToSummarize(before cutoff: Date) throws -> [Day] {
        try noteFiles().keys.compactMap(Self.day).filter { day in
            day.at(hour: Self.endOfDayHour, in: calendar) <= cutoff && summary(of: day) == nil
        }
        .sorted()
    }

    /// A day's summary, if it was written after the note last changed.
    private func summary(of day: Day) -> String? {
        let url = folder.appending(path: "\(day).summary.md")
        guard let written = modified(url), let noted = modified(folder.appending(path: "\(day).md")), written >= noted else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    // MARK: Files

    private func read(_ name: String) -> String? {
        try? String(contentsOf: folder.appending(path: name), encoding: .utf8)
    }

    private func write(_ text: String, to name: String) throws {
        let url = folder.appending(path: name)
        try Data(text.utf8).write(to: url, options: .atomic)
        try reindex(name, text: text, modified: modified(url) ?? now())
    }

    /// Indexes note files that are new or changed since last time, and forgets deleted ones.
    private func refresh() throws {
        let files = try noteFiles()
        let indexed = try index.indexed()
        for (name, modified) in files where indexed[name] != modified {
            try reindex(name, text: read(name) ?? "", modified: modified)
        }
        for name in indexed.keys where files[name] == nil {
            try index.remove(name)
        }
    }

    private func reindex(_ name: String, text: String, modified: Date) throws {
        let entries = NoteLine.entries(in: text, day: Self.day(name), name: name, calendar: calendar)
        try index.replace(name, modified: modified, with: entries, calendar: calendar)
    }

    /// Daily notes ("2026-11-27.md") and the temporary file, with their modified dates.
    private func noteFiles() throws -> [String: Date] {
        let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])
        return urls.reduce(into: [:]) { files, url in
            let name = url.lastPathComponent
            guard name == Self.temporaryFile || Self.day(name) != nil else { return }
            files[name] = modified(url)
        }
    }

    /// The day a daily note is for, from its name: "2026-11-27.md".
    private static func day(_ file: String) -> Day? {
        file.hasSuffix(".md") ? Day(file.dropLast(3)) : nil
    }

    private func modified(_ url: URL) -> Date? {
        try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    /// One line, with passwords hidden and nothing that could break the hidden comment.
    private static func clean(_ text: String) -> String {
        Redaction.hidingSecrets(in: text).text
            .split(whereSeparator: \.isNewline).joined(separator: " ")
            .replacing("<!--", with: "<!-")
            .trimmingCharacters(in: .whitespaces)
    }
}
