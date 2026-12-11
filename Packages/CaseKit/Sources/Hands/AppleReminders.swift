import EventKit

public enum AppleReminders {
    public struct Item: Sendable, Equatable {
        public var id: String
        public var title: String
        public var due: Date?
        public var isRepeating: Bool
        public var isDone = false
        public var body: String?
        public var isAllDay = false
        public var created: Date?

        public init(id: String, title: String, due: Date? = nil, isRepeating: Bool = false, isDone: Bool = false, body: String? = nil,
                    isAllDay: Bool = false, created: Date? = nil) {
            self.id = id
            self.title = title
            self.due = due
            self.isRepeating = isRepeating
            self.isDone = isDone
            self.body = body
            self.isAllDay = isAllDay
            self.created = created
        }

        public func isLate(at now: Date = .now, calendar: Calendar = .current) -> Bool {
            guard !isDone, let due else { return false }
            guard isAllDay else { return due < now }
            return calendar.startOfDay(for: due) < calendar.startOfDay(for: now)
        }
    }

    public enum Repeat: String, Sendable, CaseIterable {
        case daily, weekdays, weekly, monthly, yearly
    }

    public enum Failure: LocalizedError {
        case notAllowed
        case noList
        case notFound

        public var errorDescription: String? {
            switch self {
            case .notAllowed: "Case isn't allowed to use Reminders. The user can turn it on in System Settings › Privacy & Security › Reminders."
            case .noList: "Reminders has no list to add to."
            case .notFound: "That reminder is gone. List the reminders again."
            }
        }
    }

    public static var isAllowed: Bool { EKEventStore.authorizationStatus(for: .reminder) == .fullAccess }

    public static let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders")!

    @concurrent
    public static func add(_ title: String, at due: Date?, repeating: Repeat? = nil, body: String? = nil, caseNote: String? = nil, url: URL? = nil,
                           calendar: Calendar = .current) async throws -> Item {
        let store = try await allowedStore()
        guard let list = store.defaultCalendarForNewReminders() else { throw Failure.noList }
        let reminder = EKReminder(eventStore: store)
        reminder.calendar = list
        reminder.title = title
        let text = [body, caseNote.map(caseNoteTag)].compactMap(\.self).joined(separator: "\n\n")
        reminder.notes = text.isEmpty ? nil : text
        reminder.url = url
        if let due {
            reminder.dueDateComponents = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: due)
            reminder.addAlarm(EKAlarm(absoluteDate: due))
            if let repeating { reminder.addRecurrenceRule(rule(repeating)) }
        }
        try store.save(reminder, commit: true)
        return item(reminder)
    }

    @concurrent
    public static func upcoming() async throws -> [Item] {
        let store = try await allowedStore()
        let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
        let items = await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                continuation.resume(returning: (reminders ?? []).map(item))
            }
        }
        return items.sorted { ($0.due ?? .distantFuture) < ($1.due ?? .distantFuture) }
    }

    // Reminders' ids can change after a full iCloud sync, so a reminder made for a note also carries the note's id.
    @concurrent
    public static func forNotes(_ ids: [String: String]) async throws -> [String: Item] {
        let store = try await allowedStore()
        var found: [String: Item] = [:]
        var missing: [String: String] = [:]
        for (note, id) in ids {
            if let reminder = store.calendarItem(withIdentifier: id) as? EKReminder { found[note] = item(reminder) } else { missing[caseNoteTag(note)] = note }
        }
        guard !missing.isEmpty else { return found }
        let all = await withCheckedContinuation { continuation in
            store.fetchReminders(matching: store.predicateForReminders(in: nil)) { reminders in
                continuation.resume(returning: (reminders ?? []).map(item))
            }
        }
        for reminder in all {
            guard let marked = reminder.body.flatMap({ text in missing.keys.first { text.contains($0) } }), let note = missing[marked] else { continue }
            found[note] = reminder
        }
        return found
    }

    @concurrent
    public static func doneToday(calendar: Calendar = .current) async throws -> [Item] {
        let store = try await allowedStore()
        let predicate = store.predicateForCompletedReminders(withCompletionDateStarting: calendar.startOfDay(for: .now), ending: nil, calendars: nil)
        return await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { reminders in
                let done = (reminders ?? []).sorted { ($0.completionDate ?? .distantPast) > ($1.completionDate ?? .distantPast) }
                continuation.resume(returning: done.map(item))
            }
        }
    }

    @concurrent
    public static func complete(_ id: String, done: Bool = true) async throws -> Item {
        let store = try await allowedStore()
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else { throw Failure.notFound }
        guard reminder.isCompleted != done else { return item(reminder) }
        reminder.isCompleted = done
        try store.save(reminder, commit: true)
        return item(reminder)
    }

    @concurrent
    public static func delete(_ id: String) async throws -> Item {
        let store = try await allowedStore()
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else { throw Failure.notFound }
        let deleted = item(reminder)
        try store.remove(reminder, commit: true)
        return deleted
    }

    // MARK: Helpers

    private static func allowedStore() async throws -> EKEventStore {
        let store = EKEventStore()
        guard (try? await store.requestFullAccessToReminders()) == true else { throw Failure.notAllowed }
        return store
    }

    private static func item(_ reminder: EKReminder) -> Item {
        let due = reminder.dueDateComponents
        return Item(id: reminder.calendarItemIdentifier, title: reminder.title ?? "", due: due.flatMap(Calendar.current.date),
                    isRepeating: reminder.hasRecurrenceRules, isDone: reminder.isCompleted, body: reminder.notes,
                    isAllDay: due != nil && due?.hour == nil, created: reminder.creationDate)
    }

    private static func caseNoteTag(_ note: String) -> String { "From your Case notes (\(note))" }

    private static func rule(_ repeating: Repeat) -> EKRecurrenceRule {
        switch repeating {
        case .daily: EKRecurrenceRule(recurrenceWith: .daily, interval: 1, end: nil)
        case .weekly: EKRecurrenceRule(recurrenceWith: .weekly, interval: 1, end: nil)
        case .monthly: EKRecurrenceRule(recurrenceWith: .monthly, interval: 1, end: nil)
        case .yearly: EKRecurrenceRule(recurrenceWith: .yearly, interval: 1, end: nil)
        case .weekdays:
            EKRecurrenceRule(
                recurrenceWith: .weekly, interval: 1,
                daysOfTheWeek: [.monday, .tuesday, .wednesday, .thursday, .friday].map { EKRecurrenceDayOfWeek($0) },
                daysOfTheMonth: nil, monthsOfTheYear: nil, weeksOfTheYear: nil, daysOfTheYear: nil, setPositions: nil, end: nil
            )
        }
    }
}
