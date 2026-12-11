import Foundation
import Hands
import Notes

// Reminders grouped by the day they were made, newest day first, with ones of unknown day last.
// In a day, open ones come first by due time (no time last), then done ones.
public enum ReminderDays {
    public struct Group: Equatable, Sendable {
        public var day: Day?
        public var items: [AppleReminders.Item]
    }

    public static func grouped(_ items: [AppleReminders.Item], calendar: Calendar) -> [Group] {
        let byDay = Dictionary(grouping: items) { item in item.created.map { Day($0, in: calendar) } }
        return byDay.keys.sorted(by: newestFirst).map { Group(day: $0, items: ordered(byDay[$0] ?? [])) }
    }

    private static func newestFirst(_ one: Day?, _ other: Day?) -> Bool {
        switch (one, other) {
        case let (one?, other?): one > other
        case (.some, nil): true
        case (nil, _): false
        }
    }

    private static func ordered(_ items: [AppleReminders.Item]) -> [AppleReminders.Item] {
        items.enumerated().sorted { first, second in
            let (one, other) = (first.element, second.element)
            if one.isDone != other.isDone { return !one.isDone }
            switch (one.due, other.due) {
            case let (oneDue?, otherDue?) where oneDue != otherDue: return oneDue < otherDue
            case (.some, nil): return true
            case (nil, .some): return false
            default: return first.offset < second.offset
            }
        }
        .map(\.element)
    }
}
