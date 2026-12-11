import AppKit
import Brain
import CaseCore
import Embeddings
import Hands
import Notes
import NotchUI
import os
import Tools

final class NotesKeeper {
    nonisolated private static let log = Logger(subsystem: "com.manav.case", category: "notes")

    let embedder = QwenEmbedder()
    private(set) lazy var store = try? NotesStore(embedder: embedder)
    private let window: WindowModel
    private var ideasTask: Task<Void, Never>?
    private var notesShown = 0
    private var remindersShown = 0

    init(window: WindowModel) {
        self.window = window
        window.onCompleteReminder = { [weak self] in self?.completeReminder($0) }
        window.onRenameProject = { [weak self] in self?.renameProject($0, to: $1) }
        window.onDeleteProject = { [weak self] in self?.deleteProject($0) }
        window.onAllowReminders = { NSWorkspace.shared.open(AppleReminders.settings) }
    }

    // MARK: Notes page

    func refreshNotes() {
        guard let store else { return }
        notesShown += 1
        let asked = notesShown
        let calendar = Calendar.current
        let today = Day(.now, in: calendar)
        Task {
            let days = (try? await store.days(from: today.adding(-90, in: calendar), to: today)) ?? []
            let projects = (try? await store.projects()) ?? []
            let reminders = await ToDos.state(of: days.flatMap(\.entries), healing: store) ?? [:]
            guard asked == notesShown else { return }
            window.notes = days.reversed().map { Self.noteDay($0, today: today, calendar: calendar, reminders: reminders) }
            window.projects = projects.map { ProjectRow(name: $0.name, notes: $0.notes) }
            if let project = window.notesProject, !projects.contains(where: { $0.name == project }) { window.notesProject = nil }
        }
    }

    private func renameProject(_ name: String, to new: String) {
        guard let store else { return }
        Task {
            do {
                let renamed = try await store.renameProject(name, to: new)
                if window.notesProject == name { window.notesProject = renamed.name }
                ActivityLog.record("project renamed", ["merged": .bool(renamed.merged), "notes": .number(Double(renamed.moved)),
                                                       "from": "window"])
            } catch {
                Self.log.error("Couldn't rename a project: \(error.localizedDescription, privacy: .public)")
            }
            refreshNotes()
        }
    }

    private func deleteProject(_ name: String) {
        guard let store else { return }
        Task {
            do {
                let deleted = try await store.deleteProject(name)
                ActivityLog.record("project deleted", ["notes": .number(Double(deleted.unlinked)), "from": "window"])
            } catch {
                Self.log.error("Couldn't delete a project: \(error.localizedDescription, privacy: .public)")
            }
            refreshNotes()
        }
    }

    private static func noteDay(_ day: DayNotes, today: Day, calendar: Calendar, reminders: [String: AppleReminders.Item]) -> NoteDay {
        let rows = day.entries.sorted { $0.at > $1.at }.map { entry in
            var file: String?
            if case .file(let name) = entry.source, !name.isEmpty { file = name }
            return NoteRow(id: entry.id, time: FriendlyDate.time(entry.at, calendar: calendar), text: entry.text, project: entry.project,
                           link: entry.link, file: file, reminder: reminders[entry.id]?.id, isLearned: entry.isLearned)
        }
        return NoteDay(id: day.day.description, title: day.title(today: today, calendar: calendar), date: day.detail(today: today, calendar: calendar),
                       notes: rows)
    }

    // MARK: Questions on a new chat

    func refreshIdeas() {
        guard let store, ideasTask == nil else { return }
        let calendar = Calendar.current
        let today = Day(.now, in: calendar)
        ideasTask = Task {
            defer { ideasTask = nil }
            let entries = ((try? await store.days(from: today.adding(-90, in: calendar), to: today)) ?? []).flatMap(\.entries)
            guard let input = NoteQuestions.input(entries, today: today, calendar: calendar) else {
                window.ideas = NoteQuestions.starters
                return
            }
            if let kept = NoteQuestions.Kept.load(), kept.isFor(input) {
                window.ideas = kept.questions
                return
            }
            let built = NoteQuestions.fallback(entries, today: today, calendar: calendar)
            if window.ideas.isEmpty { window.ideas = built }
            guard let written = await NoteQuestions.ask(input, using: { try await ClaudeCLI.complete($0, instructions: $1) }) else {
                window.ideas = built
                return
            }
            let questions = NoteQuestions.toppedUp(written, with: built)
            NoteQuestions.Kept(for: input, questions: questions).save()
            window.ideas = questions
        }
    }

    // MARK: Reminders page

    func refreshReminders() {
        remindersShown += 1
        let asked = remindersShown
        Task {
            do {
                async let open = AppleReminders.upcoming()
                async let done = AppleReminders.doneToday()
                let items = try await open + done
                guard asked == remindersShown else { return }
                window.remindersAllowed = true
                window.reminderDays = Self.reminderDays(items, calendar: .current)
            } catch AppleReminders.Failure.notAllowed {
                guard asked == remindersShown else { return }
                window.remindersAllowed = false
                window.reminderDays = []
            } catch {
                Self.log.error("Couldn't read reminders: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private static func reminderDays(_ items: [AppleReminders.Item], calendar: Calendar) -> [ReminderDay] {
        let today = Day(.now, in: calendar)
        return ReminderDays.grouped(items, calendar: calendar).map { group in
            let rows = group.items.map(reminderRow)
            guard let day = group.day else { return ReminderDay(id: "earlier", title: "Earlier", date: "Earlier", rows: rows) }
            return ReminderDay(id: day.description, title: day.title(today: today, calendar: calendar),
                               date: day.detail(today: today, calendar: calendar), rows: rows)
        }
    }

    private static func reminderRow(_ item: AppleReminders.Item) -> ReminderRow {
        ReminderRow(id: item.id, title: item.title, due: item.due.map { FriendlyDate.day($0) }, isLate: item.isLate(),
                    isRepeating: item.isRepeating, isDone: item.isDone)
    }

    private func completeReminder(_ row: ReminderRow) {
        let done = !row.isDone
        window.markReminder(row.id, done: done)
        remindersShown += 1
        Task {
            do {
                _ = try await AppleReminders.complete(row.id, done: done)
                ActivityLog.record(done ? "reminder done" : "reminder reopened", ["title": .string(row.title), "from": "window"])
            } catch {
                Self.log.error("Couldn't change a reminder: \(error.localizedDescription, privacy: .public)")
                refreshReminders()
            }
        }
    }

    // MARK: In the background

    func startEndOfDay() {
        guard let store else { return }
        let instructions = Instructions.summary
        let run: @Sendable () async -> Void = { await store.endOfDay { try await ClaudeCLI.complete($0, instructions: instructions) } }
        Task {
            while true {
                await run()
                try? await Task.sleep(for: .seconds(max(store.nextEndOfDay(after: .now).timeIntervalSinceNow, 60)))
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { _ in
            Task { await run() }
        }
    }

    func startMeaningSearch() {
        catchUpMeaningSearch()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.catchUpMeaningSearch() }
        }
    }

    private func catchUpMeaningSearch() {
        Task { [embedder, store] in
            if await !embedder.isDownloaded {
                let start = ContinuousClock.now
                let ready = await embedder.prepare()
                ActivityLog.record("meaning search", ["ready": .bool(ready), "seconds": .number((ContinuousClock.now - start) / .seconds(1))])
                guard ready else { return }
            }
            await store?.embedMissing()
        }
    }
}
