import CaseCore
import Foundation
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
        window.onSetClose = { [weak self] id, close in self?.setClose(id, close) }
        window.onForgetPerson = { [weak self] id in self?.forget(id) }
    }

    func refresh() {
        show(store.load())
    }

    private func show(_ knows: Knows) {
        window.aboutYou = knows.you
        window.people = knows.people.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }.map { person in
            PersonRow(id: person.id, name: person.name, about: person.about,
                      numbers: person.numbers.isEmpty ? nil : person.numbers.joined(separator: " · "), texting: person.texting,
                      close: person.close,
                      before: person.before.reversed().map { PersonRow.Was($0.text, until: FriendlyDate.day($0.until)) })
        }
        window.apps = KnownApp.allCases.map { app in
            AppRow(id: app.rawValue, name: app.name, hint: app.hint,
                   lines: knows.apps[app] ?? [])
        }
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
        let before = store.load()
        window.memoryState = .working
        window.memoryUpdated = []
        Task {
            do {
                let saved = try await save(edit, asked, before: before)
                guard saved != before else {
                    window.memoryState = .unchanged
                    return
                }
                window.memoryDraft = ""
                window.memoryUpdated = saved.changed(since: before)
                window.memoryState = .updated
                show(saved)
                ActivityLog.record("knows changed", ["request": .string(Redaction.hidingAll(in: request)), "by": .string("you")])
                onChanged()
                try? await Task.sleep(for: .seconds(8))
                if window.memoryState == .updated {
                    window.memoryUpdated = []
                    window.memoryState = .idle
                }
            } catch {
                window.memoryState = .failed(error.localizedDescription)
                Self.log.error("Couldn't change Case's memory: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func save(_ edit: MemoryEdit, _ asked: String, before: Knows) async throws -> Knows {
        switch edit {
        case .you:
            let changed = try await LinesChange.apply(asked, to: before.you)
            return try store.update { knows in
                knows.you = LinesChange.rebased(changed, from: before.you, onto: knows.you)
                guard AboutYou().fits(knows.you) else { throw MemoryFull() }
            }
        case .app(let id):
            guard let app = KnownApp(rawValue: id) else { throw LinesChange.Failure.noList }
            let changed = try await LinesChange.apply(asked, to: before.apps[app] ?? [], about: "how the user uses \(app.name)")
            return try store.update { knows in
                knows.apps[app] = LinesChange.rebased(changed, from: before.apps[app] ?? [], onto: knows.apps[app] ?? [])
                guard AppNotes(app).fits(knows.apps[app] ?? []) else { throw MemoryFull() }
            }
        case .people:
            let answer = try await PeopleChange.ask(asked, knowing: before)
            return store.update { $0 = answer.applied(to: $0) }
        case .person(let id):
            guard let name = before.person(id)?.name else { throw PeopleChange.Failure.nothingAsked }
            let answer = try await PeopleChange.ask("About \(name): \(asked)", knowing: before)
            return store.update { $0 = answer.applied(to: $0) }
        }
    }

    private func setClose(_ id: String, _ close: Bool) {
        show(store.update { knows in
            guard let index = knows.people.firstIndex(where: { $0.id == id }) else { return }
            knows.people[index].close = close
        })
        onChanged()
    }

    private func forget(_ id: String) {
        show(store.update { $0.forget(id) })
        ActivityLog.record("knows changed", ["forgot": .string("a person"), "by": .string("you")])
        onChanged()
    }
}
