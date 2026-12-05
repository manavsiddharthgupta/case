import Accelerate
import CaseCore
import Foundation
import Safety

public struct DayNotes: Sendable, Equatable {
    public var day: Day
    public var entries: [Entry]
    public var summary: String?
}

public actor NotesStore {
    public static let endOfDayHour = 23
    private static let meaningLimit = 8
    private static let fewestToCentre = 20

    public nonisolated let calendar: Calendar
    private let folder: URL
    private let index: NotesIndex
    private let now: @Sendable () -> Date
    private let embedder: (any Embedder)?
    private var isEndingDay = false
    private var embedding: Task<Void, Never>?
    private var queued: Task<Void, Never>?
    private var centre: (count: Int, mean: [Float])?
    private var summariesSeen: [String: Date] = [:]

    public init(folder: URL = Paths.notes, index: URL? = Paths.notesIndex, calendar: Calendar = .current,
                embedder: (any Embedder)? = nil, now: @escaping @Sendable () -> Date = { .now }) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        self.folder = folder
        self.index = try NotesIndex(file: index)
        self.calendar = calendar
        self.embedder = embedder
        self.now = now
    }

    public var today: Day { Day(now(), in: calendar) }

    // MARK: Writing

    @discardableResult
    public func add(_ text: String, record: Record? = nil, source: String? = nil, file: NoteFile? = nil, link: URL? = nil) throws -> Entry {
        let id = String(UUID().uuidString.lowercased().prefix(8))
        let entry = Entry(id: id, at: now(), text: Self.clean(text), record: record, source: source.map(Self.clean), file: file,
                          link: link.flatMap(LinkPolicy.forNotes))
        let name = "\(today).md"
        var file = read(name) ?? "# \(today.heading(in: calendar))\n\n"
        if !file.hasSuffix("\n") { file += "\n" }
        try append(entry, as: file + NoteLine.text(of: entry, in: calendar) + "\n", to: name)
        Task { await embedMissing() }
        return entry
    }

    public func remove(_ id: String) throws -> Entry? {
        try refresh()
        guard let name = try index.file(of: id), let entry = try index.entry(id), let file = read(name) else { return nil }
        var lines = file.components(separatedBy: "\n")
        guard let line = Self.line(of: id, in: lines, file: name) else { return nil }
        lines.remove(at: line)
        try write(lines.joined(separator: "\n"), to: name)
        return entry
    }

    @discardableResult
    public func moveFile(of id: String, to path: String) throws -> Entry? {
        try refresh()
        guard let name = try index.file(of: id), var entry = try index.entry(id), entry.file != nil, let file = read(name) else { return nil }
        var lines = file.components(separatedBy: "\n")
        guard let line = Self.line(of: id, in: lines, file: name) else { return nil }
        entry.file?.path = path
        lines[line] = NoteLine.text(of: entry, in: calendar)
        try write(lines.joined(separator: "\n"), to: name)
        return entry
    }

    private static func line(of id: String, in lines: [String], file name: String) -> Int? {
        if let line = lines.firstIndex(where: { $0.contains("\"id\":\"\(id)\"") }) { return line }
        guard id.hasPrefix(name + "-"), let number = Int(id.dropFirst(name.count + 1)), lines.indices.contains(number - 1) else { return nil }
        return number - 1
    }

    // MARK: Reading

    public func search(_ query: String, from: Day? = nil, to: Day? = nil, limit: Int = 20) async throws -> [Found] {
        try refresh()
        let words = try index.search(query, from: from, to: to, limit: limit)
        guard let embedder, let question = await embedder.query(query) else { return words.entries.map(Found.note) }
        let byMeaning = try meaning(question, with: embedder, from: from, to: to, limit: min(limit, Self.meaningLimit))
        let byWords = try words.allWords ? words.entries : numbers(in: query, from: from, to: to, limit: limit)
        return Self.merged([(byWords.map(Found.note), 1), (byMeaning, 1)], limit: limit)
    }

    private func meaning(_ question: [Float], with embedder: any Embedder, from: Day?, to: Day?, limit: Int) throws -> [Found] {
        let mean = try centre(of: embedder.model)
        let centred = mean.map { Self.unit(vDSP.subtract(question, $0)) }
        return try index.embedded(model: embedder.model, from: from, to: to)
            .filter { vDSP.dot(question, $0.vector) >= embedder.closeEnough }
            .map { candidate in
                guard let mean, let centred else { return (found: candidate.found, score: vDSP.dot(question, candidate.vector)) }
                return (found: candidate.found, score: vDSP.dot(centred, Self.unit(vDSP.subtract(candidate.vector, mean))))
            }
            .sorted { $0.score > $1.score }
            .prefix(limit)
            .map(\.found)
    }

    // Later notes about the same thing as each shown note, newest first: a note is only true as of when it was
    // written, and a later one may finish, change or cancel it. The threshold was measured on real notes with
    // Qwen3-Embedding-0.6B; it may need retuning as the notes grow or if the model changes.
    public func later(than shown: [Entry]) async throws -> [String: [Entry]] {
        guard let embedder, let earliest = shown.map(\.at).min() else { return [:] }
        await embedMissing()
        try refresh()
        guard let mean = try centre(of: embedder.model) else { return [:] }
        let shownIDs = Set(shown.map(\.id))
        let notes = try index.embedded(model: embedder.model, from: Day(earliest, in: calendar), to: nil).compactMap { candidate in
            candidate.found.entry.map { (entry: $0, vector: Self.unit(vDSP.subtract(candidate.vector, mean))) }
        }
        let vectors = Dictionary(notes.map { ($0.entry.id, $0.vector) }, uniquingKeysWith: { first, _ in first })
        var later: [String: [Entry]] = [:]
        for entry in shown {
            guard let vector = vectors[entry.id] else { continue }
            let matches = notes
                .filter { $0.entry.at > entry.at && !shownIDs.contains($0.entry.id) && vDSP.dot(vector, $0.vector) >= Self.sameThing }
                .map(\.entry)
                .sorted { $0.at > $1.at }
                .prefix(Self.mostLater)
            if !matches.isEmpty { later[entry.id] = Array(matches) }
        }
        return later
    }

    private static let sameThing: Float = 0.35
    private static let mostLater = 2

    private func numbers(in query: String, from: Day?, to: Day?, limit: Int) throws -> [Entry] {
        let numbers = query.split { !$0.isNumber }.joined(separator: " ")
        guard !numbers.isEmpty else { return [] }
        let found = try index.search(numbers, from: from, to: to, limit: limit)
        return found.allWords ? found.entries : []
    }

    private func centre(of model: String) throws -> [Float]? {
        let count = try index.vectorCount(model: model)
        if let centre, centre.count == count { return centre.mean }
        guard count >= Self.fewestToCentre else { return nil }
        let vectors = try index.vectors(model: model)
        guard let first = vectors.first else { return nil }
        let mean = vectors.dropFirst().reduce(first) { vDSP.add($0, $1) }
        centre = (count, vDSP.divide(mean, Float(vectors.count)))
        return centre?.mean
    }

    private static func unit(_ vector: [Float]) -> [Float] {
        let length = vDSP.sumOfSquares(vector).squareRoot()
        return length > 0 ? vDSP.divide(vector, length) : vector
    }

    static func merged(_ lists: [(found: [Found], weight: Double)], limit: Int) -> [Found] {
        var scores: [String: Double] = [:]
        var order: [Found] = []
        for (found, weight) in lists {
            for (rank, result) in found.enumerated() {
                if scores[result.id] == nil { order.append(result) }
                scores[result.id, default: 0] += weight / Double(60 + rank)
            }
        }
        return Array(order.enumerated().sorted { a, b in
            let (left, right) = (scores[a.element.id]!, scores[b.element.id]!)
            return left != right ? left > right : a.offset < b.offset
        }.map(\.element).prefix(limit))
    }

    public func records(_ filter: RecordFilter, limit: Int = 200) throws -> [Entry] {
        try refresh()
        return try index.records(filter, limit: limit)
    }

    public func files(from: Day? = nil, to: Day? = nil) throws -> [Entry] {
        try refresh()
        return try index.filed(from: from, to: to)
    }

    public func note(_ id: String) throws -> Entry? {
        try refresh()
        return try index.entry(id)
    }

    public func days(from: Day, to: Day) throws -> [DayNotes] {
        try refresh()
        let byDay = Dictionary(grouping: try index.entries(from: from, to: to)) { Day($0.at, in: calendar) }
        return byDay.keys.sorted().map { DayNotes(day: $0, entries: byDay[$0]!, summary: summary(of: $0)) }
    }

    // MARK: End of day

    public func endOfDay(summarize: @Sendable (String) async throws -> String) async {
        guard !isEndingDay else { return }
        isEndingDay = true
        defer { isEndingDay = false }
        let cutoff = lastEndOfDay
        for day in (try? daysToSummarize(before: cutoff)) ?? [] {
            let entries = (try? index.entries(from: day, to: day)) ?? []
            guard !entries.isEmpty else { continue }
            let note = entries.map { "\($0.at.formatted(date: .omitted, time: .shortened)) · \($0.text)" }.joined(separator: "\n")
            guard let summary = try? await summarize(note), !summary.isEmpty else { continue }
            try? Data(summary.utf8).write(to: folder.appending(path: "\(day).summary.md"), options: .atomic)
        }
        await embedMissing()
    }

    // MARK: Meaning

    public func embedMissing() async {
        guard let embedder else { return }
        if let queued { return await queued.value }
        let previous = embedding
        let run = Task {
            await previous?.value
            queued = nil
            try? await embedEverything(with: embedder)
        }
        queued = run
        embedding = run
        await run.value
    }

    func fingerprintCounts() throws -> (stored: Int, missing: Int) {
        try refresh()
        return (try index.vectorCount(), try index.unembedded(model: embedder?.model ?? "", limit: .max).count)
    }

    private func embedEverything(with embedder: any Embedder) async throws {
        try refresh()
        while case let batch = try index.unembedded(model: embedder.model, limit: 32), !batch.isEmpty {
            guard let vectors = await embedder.documents(batch.map(\.text)), vectors.count == batch.count else { return }
            try index.store(zip(batch.map(\.hash), vectors).map { ($0, $1) }, model: embedder.model)
        }
        try index.pruneVectors(keeping: embedder.model)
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

    private func daysToSummarize(before cutoff: Date) throws -> [Day] {
        try noteFiles().keys.compactMap(Self.day).filter { day in
            day.at(hour: Self.endOfDayHour, in: calendar) <= cutoff && summary(of: day) == nil
        }
        .sorted()
    }

    private func summary(of day: Day) -> String? {
        let url = folder.appending(path: "\(day).summary.md")
        guard let written = modified(url), let noted = modified(folder.appending(path: "\(day).md")), written >= noted else { return nil }
        return try? String(contentsOf: url, encoding: .utf8)
    }

    // MARK: Files

    private func read(_ name: String) -> String? {
        try? String(contentsOf: folder.appending(path: name), encoding: .utf8)
    }

    private func append(_ entry: Entry, as text: String, to name: String) throws {
        let url = folder.appending(path: name)
        guard let before = modified(url), try index.indexed()[name] == before else { return try write(text, to: name) }
        try Data(text.utf8).write(to: url, options: .atomic)
        try index.append(entry, to: name, modified: modified(url) ?? now(), calendar: calendar)
        if let day = Self.day(name) { try updateSummary(day) }
    }

    private func write(_ text: String, to name: String) throws {
        let url = folder.appending(path: name)
        try Data(text.utf8).write(to: url, options: .atomic)
        try reindex(name, text: text, modified: modified(url) ?? now())
    }

    private func refresh() throws {
        let files = try listing()
        let notes = files.filter { Self.isNote($0.key) }
        let indexed = try index.indexed()
        for (name, modified) in notes where indexed[name] != modified {
            try reindex(name, text: read(name) ?? "", modified: modified)
        }
        for name in indexed.keys where notes[name] == nil {
            try index.remove(name)
            if let day = Self.day(name) { try updateSummary(day) }
        }
        let summaries = files.filter { Self.summaryDay($0.key) != nil }
        for name in Set(summaries.keys).union(summariesSeen.keys) where summaries[name] != summariesSeen[name] {
            try updateSummary(Self.summaryDay(name)!)
        }
        summariesSeen = summaries
    }

    private func reindex(_ name: String, text: String, modified: Date) throws {
        guard let day = Self.day(name) else { return }
        let entries = NoteLine.entries(in: text, day: day, name: name, calendar: calendar)
        try index.replace(name, modified: modified, with: entries, calendar: calendar)
        try updateSummary(day)
    }

    private func updateSummary(_ day: Day) throws {
        try index.setSummary(summary(of: day), for: day)
    }

    private func noteFiles() throws -> [String: Date] {
        try listing().filter { Self.isNote($0.key) }
    }

    private static func isNote(_ name: String) -> Bool {
        day(name) != nil
    }

    private func listing() throws -> [String: Date] {
        let urls = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.contentModificationDateKey])
        return urls.reduce(into: [:]) { files, url in files[url.lastPathComponent] = modified(url) }
    }

    private static func day(_ file: String) -> Day? {
        file.hasSuffix(".md") ? Day(file.dropLast(3)) : nil
    }

    private static func summaryDay(_ file: String) -> Day? {
        file.hasSuffix(".summary.md") ? Day(file.dropLast(11)) : nil
    }

    private func modified(_ url: URL) -> Date? {
        var url = url
        url.removeAllCachedResourceValues()
        return try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
    }

    private static func clean(_ text: String) -> String {
        Redaction.hidingSecrets(in: text).text
            .split(whereSeparator: \.isNewline).joined(separator: " ")
            .replacing("<!--", with: "<!-")
            .trimmingCharacters(in: .whitespaces)
    }
}
