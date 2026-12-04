import CaseCore
import Foundation

/// Every meeting, a folder each: `meeting.json` says what it was, `lines.jsonl` gets each line the moment it's
/// heard, so a crash loses at most the sentence being said, and `audio/` holds the sound only until the notes are
/// written. Nothing is kept anywhere else.
public struct MeetingStore: Sendable {
    public let folder: URL

    public init(folder: URL = Paths.meetings) {
        self.folder = folder
    }

    public func create(_ record: MeetingRecord) throws {
        try FileManager.default.createDirectory(at: audioFolder(record.id), withIntermediateDirectories: true)
        try save(record)
    }

    public func save(_ record: MeetingRecord) throws {
        try write(record, to: file(record.id, "meeting.json"))
    }

    public func record(_ id: String) -> MeetingRecord? {
        read(MeetingRecord.self, from: file(id, "meeting.json"))
    }

    /// Adds a line to the end, in one short write. Callers take turns: two writes at once could mix their bytes.
    public func append(_ line: TranscriptLine, to id: String) throws {
        let url = file(id, "lines.jsonl")
        let data = try JSONEncoder().encode(line) + [0x0A]
        guard let handle = try? FileHandle(forWritingTo: url) else { return try data.write(to: url) }
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: data)
    }

    /// Every line kept, in the order heard. A line cut off by a crash is skipped.
    public func lines(_ id: String) -> [TranscriptLine] {
        guard let data = try? Data(contentsOf: file(id, "lines.jsonl")) else { return [] }
        return data.split(separator: 0x0A).compactMap { try? JSONDecoder().decode(TranscriptLine.self, from: Data($0)) }
    }

    /// Puts every line back, as after speakers are told apart. Written whole, so a crash leaves the old or the new.
    public func replaceLines(_ lines: [TranscriptLine], of id: String) throws {
        let encoder = JSONEncoder()
        let data = try lines.reduce(into: Data()) { data, line in data += try encoder.encode(line) + [0x0A] }
        try data.write(to: file(id, "lines.jsonl"), options: .atomic)
    }

    public func saveNotes(_ notes: MeetingNotes, of id: String) throws {
        try write(notes, to: file(id, "notes.json"))
    }

    /// The meeting's notes, once they're written.
    public func notes(_ id: String) -> MeetingNotes? {
        read(MeetingNotes.self, from: file(id, "notes.json"))
    }

    /// Meetings over, whose notes aren't written yet and haven't failed: to write after a crash or quit.
    public func waitingForNotes() -> [MeetingRecord] {
        all().filter { $0.ended != nil && $0.notesFailed != true && notes($0.id) == nil }
    }

    /// Every meeting, newest first.
    public func all() -> [MeetingRecord] {
        let ids = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return ids.compactMap(record).sorted { $0.started > $1.started }
    }

    /// Meetings that never ended, because Case quit or crashed during them.
    public func unfinished() -> [MeetingRecord] {
        all().filter { $0.ended == nil }
    }

    /// Meetings cut off by Case quitting or crashing, closed at their last line. Returns them, to finish their notes.
    @discardableResult
    public func finishInterrupted() -> [MeetingRecord] {
        unfinished().map { record in
            var record = record
            let heard = lines(record.id).map(\.end).max() ?? 0
            record.ended = record.started.addingTimeInterval(heard)
            try? save(record)
            return record
        }
    }

    /// Where each side's sound goes while the meeting is on.
    public func audioFolder(_ id: String) -> URL {
        folder.appending(path: id, directoryHint: .isDirectory).appending(path: "audio", directoryHint: .isDirectory)
    }

    /// The sound goes for good once the notes are written; only the text stays.
    public func deleteAudio(_ id: String) {
        try? FileManager.default.removeItem(at: audioFolder(id))
    }

    /// Audio left behind once it's been used, like after a crash between finding speakers and deleting it. A
    /// meeting whose speakers haven't been looked for yet keeps its audio until they have.
    public func deleteLeftoverAudio() {
        for record in all() where record.speakersFound == true { deleteAudio(record.id) }
    }

    public func delete(_ id: String) {
        try? FileManager.default.removeItem(at: folder.appending(path: id, directoryHint: .isDirectory))
    }

    /// Readable JSON, dates as ISO 8601, written whole so a crash leaves the old file or the new.
    private func write(_ value: some Encodable, to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: url, options: .atomic)
    }

    private func read<Value: Decodable>(_ type: Value.Type, from url: URL) -> Value? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? Data(contentsOf: url)).flatMap { try? decoder.decode(type, from: $0) }
    }

    private func file(_ id: String, _ name: String) -> URL {
        folder.appending(path: id, directoryHint: .isDirectory).appending(path: name)
    }
}
