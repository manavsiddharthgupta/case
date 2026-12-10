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
            let reminders = await ToDos.state(of: days.flatMap(\.entries), healing: store) ?? [:]
            guard asked == notesShown else { return }
            window.notes = days.reversed().map { Self.noteDay($0, today: today, calendar: calendar, reminders: reminders) }
            if let project = window.notesProject, !NoteDay.projects(window.notes).contains(project) { window.notesProject = nil }
        }
    }

    private static func noteDay(_ day: DayNotes, today: Day, calendar: Calendar, reminders: [String: AppleReminders.Item]) -> NoteDay {
        let rows = day.entries.sorted { $0.at > $1.at }.map { entry in
            var file: String?
            if case .file(let name) = entry.source, !name.isEmpty { file = name }
            return NoteRow(id: entry.id, time: FriendlyDate.time(entry.at, calendar: calendar), text: entry.text, project: entry.project,
                           link: entry.link, file: file, reminder: reminders[entry.id]?.id, isLearned: entry.isLearned)
        }
        return NoteDay(id: day.day.description, title: day.title(today: today, calendar: calendar), date: day.date(calendar: calendar), notes: rows)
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
                window.reminders = items.map { item in
                    ReminderRow(id: item.id, title: item.title, due: item.due.map { FriendlyDate.day($0) }, isLate: item.isLate(),
                                isRepeating: item.isRepeating, isDone: item.isDone)
                }
            } catch AppleReminders.Failure.notAllowed {
                guard asked == remindersShown else { return }
                window.remindersAllowed = false
                window.reminders = []
            } catch {
                Self.log.error("Couldn't read reminders: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private func completeReminder(_ row: ReminderRow) {
        let done = !row.isDone
        if let index = window.reminders.firstIndex(where: { $0.id == row.id }) { window.reminders[index].isDone = done }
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
