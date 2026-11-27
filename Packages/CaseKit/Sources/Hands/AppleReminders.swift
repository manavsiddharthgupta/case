import EventKit

/// Plain reminders, kept in Apple's Reminders app so they go off with the Mac asleep and reach the iPhone.
public enum AppleReminders {
    public struct Item: Sendable, Equatable {
        public var id: String
        public var title: String
        public var due: Date?
        public var isRepeating: Bool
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

    public static let settings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Reminders")!

    @concurrent
    public static func add(_ title: String, at due: Date, repeating: Repeat? = nil, notes: String? = nil, url: URL? = nil,
                           calendar: Calendar = .current) async throws -> Item {
        let store = try await allowedStore()
        guard let list = store.defaultCalendarForNewReminders() else { throw Failure.noList }
        let reminder = EKReminder(eventStore: store)
        reminder.calendar = list
        reminder.title = title
        reminder.notes = notes
        reminder.url = url
        reminder.dueDateComponents = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: due)
        // The due date alone doesn't alert on every device; the alarm does.
        reminder.addAlarm(EKAlarm(absoluteDate: due))
        if let repeating { reminder.addRecurrenceRule(rule(repeating)) }
        try store.save(reminder, commit: true)
        return item(reminder)
    }

    /// Reminders not done yet, soonest first. Ones without a due date come last.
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

    @concurrent
    public static func complete(_ id: String) async throws -> Item {
        let store = try await allowedStore()
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else { throw Failure.notFound }
        reminder.isCompleted = true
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

    /// macOS asks the user the first time.
    private static func allowedStore() async throws -> EKEventStore {
        let store = EKEventStore()
        guard (try? await store.requestFullAccessToReminders()) == true else { throw Failure.notAllowed }
        return store
    }

    private static func item(_ reminder: EKReminder) -> Item {
        Item(id: reminder.calendarItemIdentifier, title: reminder.title ?? "", due: reminder.dueDateComponents.flatMap(Calendar.current.date),
             isRepeating: reminder.hasRecurrenceRules)
    }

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
