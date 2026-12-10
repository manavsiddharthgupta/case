import Foundation
import Hands
import Notes

public struct ToDoBook: Sendable {
    public struct Linked: Sendable, Equatable {
        public var entry: Entry
        public var reminder: String
        public var isLinked: Bool
    }

    public var state: @Sendable (_ entries: [Entry]) async -> [String: AppleReminders.Item]
    public var make: @Sendable (_ title: String, _ due: Date?, _ note: String) async throws -> String
    public var complete: @Sendable (_ id: String) async throws -> Void

    public init(state: @escaping @Sendable ([Entry]) async -> [String: AppleReminders.Item],
                make: @escaping @Sendable (String, Date?, String) async throws -> String,
                complete: @escaping @Sendable (String) async throws -> Void) {
        self.state = state
        self.make = make
        self.complete = complete
    }

    public static let apple = ToDoBook(state: { await ToDos.state(of: $0) ?? [:] },
                                       make: { try await AppleReminders.add($0, at: $1, caseNote: $2).id },
                                       complete: { _ = try await AppleReminders.complete($0) })

    public func link(_ title: String, due: Date?, to entry: Entry, in notes: NotesStore) async throws -> Linked {
        let reminder = try await make(title, due, entry.id)
        let linked = try? await notes.update(entry.id) { $0.reminder = reminder }
        return Linked(entry: linked ?? entry, reminder: reminder, isLinked: linked != nil)
    }
}

public enum ToDos {
    // nil when Reminders couldn't be asked; a linked note missing from the result has had its reminder deleted.
    public static func state(of entries: [Entry], healing notes: NotesStore? = nil) async -> [String: AppleReminders.Item]? {
        let linked = entries.reminderIDs
        guard !linked.isEmpty else { return [:] }
        guard let found = try? await AppleReminders.forNotes(linked) else { return nil }
        if let notes {
            for (note, item) in found where linked[note] != item.id {
                _ = try? await notes.update(note) { $0.reminder = item.id }
            }
        }
        return found
    }
}
