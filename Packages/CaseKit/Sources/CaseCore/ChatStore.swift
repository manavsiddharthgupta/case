import Foundation
import os

// Each chat in its own file, as the parts it's made of, so a chat opened again looks the way it did. Chats from before,
// kept only in the activity diary, are brought over once.
public struct ChatStore: Sendable {
    public let folder: URL
    private static let log = Logger(subsystem: "com.manav.case", category: "chats")
    private static let version = 1

    public init(folder: URL = Paths.chats) {
        self.folder = folder
    }

    private struct File: Codable {
        var version: Int
        var chat: ChatLog.Chat
    }

    public func save(_ chat: ChatLog.Chat) {
        guard !chat.turns.isEmpty else { return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(File(version: Self.version, chat: chat)).write(to: file(for: chat.id), options: .atomic)
        } catch {
            Self.log.error("Couldn't save a chat: \(error.localizedDescription, privacy: .public)")
        }
    }

    // Every chat, the one used last first. A file that can't be read is skipped, not lost.
    public func load() -> [ChatLog.Chat] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.filter { $0.pathExtension == "json" }
            .compactMap { url in
                guard let data = try? Data(contentsOf: url), let file = try? decoder.decode(File.self, from: data) else {
                    Self.log.error("Couldn't read the chat in \(url.lastPathComponent, privacy: .public)")
                    return nil
                }
                return file.chat.turns.isEmpty ? nil : Self.withCurrentNames(file.chat)
            }
            .sorted { $0.updated > $1.updated }
    }

    private static func withCurrentNames(_ chat: ChatLog.Chat) -> ChatLog.Chat {
        var chat = chat
        for index in chat.turns.indices {
            chat.turns[index].parts = chat.turns[index].parts.map { part in
                guard case .step(let step) = part else { return part }
                return .step(step.withCurrentNames)
            }
        }
        return chat
    }

    public func delete(_ id: String) {
        try? FileManager.default.removeItem(at: file(for: id))
    }

    // The diary's chats become files the first time; after that the diary is only for working out what went wrong.
    public func bringOverFromDiary(_ chats: () -> [ChatLog.Chat]) {
        let done = folder.appending(path: ".brought-over")
        guard !FileManager.default.fileExists(atPath: done.path) else { return }
        let saved = Set(load().map(\.id))
        for chat in chats() where !saved.contains(chat.id) { save(chat) }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: done.path, contents: Data())
    }

    private func file(for id: String) -> URL {
        let safe = id.map { $0.isLetter || $0.isNumber || $0 == "-" ? $0 : "_" }
        return folder.appending(path: String(safe) + ".json")
    }
}
