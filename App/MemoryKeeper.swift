import CaseCore
import Connections
import Foundation
import Hands
import Knowledge
import Notes
import Tools
import NotchUI
import os
import Safety
import Setup

final class MemoryKeeper {
    nonisolated private static let log = Logger(subsystem: "com.manav.case", category: "knows")

    private let window: WindowModel
    private let store: KnowsStore
    private let notes: () -> NotesStore?
    private var learning: Task<Void, Never>?
    var onChanged: () -> Void = {}
    var onNotesChanged: () -> Void = {}

    init(window: WindowModel, store: KnowsStore = KnowsStore(), notes: @escaping () -> NotesStore?) {
        self.window = window
        self.store = store
        self.notes = notes
        window.onChangeMemory = { [weak self] edit, request in self?.change(edit, request) }
        window.onForgetPerson = { [weak self] id in self?.forget(id) }
        window.onClearApp = { [weak self] id in self?.clear(id) }
    }

    func refresh() {
        show(store.load())
    }

    private func show(_ knows: Knows) {
        window.aboutYou = knows.you
        window.people = knows.people.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }.map { person in
            PersonRow(id: person.id, name: person.name, note: person.note)
        }
        window.apps = KnownApp.allCases.filter { app in Self.isShown(app, knows: knows) }.map { app in
            AppRow(id: app.rawValue, name: app.name, note: knows.note(for: app) ?? "")
        }
    }

    // WhatsApp has a note once it's connected, or once it has something in it.
    private static func isShown(_ app: KnownApp, knows: Knows) -> Bool {
        app != .whatsapp || WhatsAppHelper.hasSession || knows.note(for: app) != nil
    }

    // MARK: Learning

    func learn(besides current: String?, quietFor: TimeInterval) {
        let previous = learning
        learning = Task {
            await previous?.value
            let chats = await Task.detached {
                ActivityLog.flush()
                let entries = ActivityLog.entries(in: ActivityLog.files())
                return ChatLog.toLearn(ChatLog.chats(in: entries), learned: ChatLog.learned(in: entries), now: .now, besides: current,
                                       within: 2 * 86400, quietFor: quietFor)
            }.value
            for chat in chats {
                guard let upTo = chat.turns.last?.asked else { continue }
                do {
                    let learned = try await Learner.learn(from: chat, store: store, notes: notes())
                    ActivityLog.record("learned", [
                        "up to": .string(upTo.ISO8601Format()), "knows": .bool(learned.knows),
                        "notes": .number(Double(learned.notes.count)), "finished": .number(Double(learned.finished.count)),
                    ], in: ActivityLog.Turn(chat: chat.id, turn: ""))
                    if learned.knows {
                        if window.page == .memory, window.memoryState != .working { refresh() }
                        onChanged()
                    }
                    if !learned.notes.isEmpty || !learned.finished.isEmpty { onNotesChanged() }
                } catch {
                    Self.log.error("Couldn't learn from a chat: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
    }

    // MARK: Changing

    private func change(_ edit: MemoryEdit, _ request: String) {
        guard window.memoryState != .working else { return }
        let asked = Redaction.hidingSecrets(in: request).text
        window.memoryState = .working
        Task {
            do {
                let (before, saved) = try await save(edit, asked)
                guard saved != before else {
                    window.memoryState = .unchanged
                    return
                }
                window.memoryDraft = ""
                window.memoryState = .updated
                show(saved)
                ActivityLog.record("knows changed", ["request": .string(Redaction.hidingAll(in: request)), "by": .string("you")])
                onChanged()
                try? await Task.sleep(for: .seconds(8))
                if window.memoryState == .updated { window.memoryState = .idle }
            } catch KnowsChange.Failure.unsure(let question) {
                window.memoryState = .asking(question)
            } catch {
                window.memoryState = .failed(error.localizedDescription)
                Self.log.error("Couldn't change Case's memory: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func save(_ edit: MemoryEdit, _ asked: String) async throws -> (from: Knows, to: Knows) {
        switch edit {
        case .you:
            let before = store.load()
            let changed = try await LinesChange.apply(asked, to: before.you)
            var from = before
            let to = try store.update { knows in
                from = knows
                knows.you = LinesChange.rebased(changed, from: before.you, onto: knows.you)
                guard AboutYou().fits(knows.you) else { throw MemoryFull() }
            }
            return (from, to)
        case .apps:
            return try await store.change { try await AppsChange.ask(asked, knowing: $0) }
        case .people:
            return try await store.change { try await PeopleChange.ask(asked, knowing: $0) }
        }
    }

    private func forget(_ id: String) {
        show(store.update { $0.forget(id) })
        ActivityLog.record("knows changed", ["forgot": .string("a person"), "by": .string("you")])
        onChanged()
    }

    private func clear(_ id: String) {
        guard let app = KnownApp(rawValue: id) else { return }
        show(store.update { $0.apps[app] = "" })
        ActivityLog.record("knows changed", ["cleared": .string(app.rawValue), "by": .string("you")])
        onChanged()
    }
}
