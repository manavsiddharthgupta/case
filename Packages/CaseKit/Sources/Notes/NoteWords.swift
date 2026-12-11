import CaseCore
import Foundation

// How a day is named in headings: "Today", "Yesterday", a weekday this past week, otherwise its date.
extension Day {
    public func title(today: Day, calendar: Calendar = .current) -> String {
        if self == today { return "Today" }
        if self == today.adding(-1, in: calendar) { return "Yesterday" }
        if isEarlierThisWeek(than: today, calendar: calendar) { return start(in: calendar).formatted(Self.style(calendar).weekday(.wide)) }
        return date(calendar: calendar)
    }

    public func date(calendar: Calendar = .current) -> String {
        start(in: calendar).formatted(Self.style(calendar).weekday(.wide).day().month(.wide))
    }

    // Shown next to the title. It's the same as the title when there's nothing to add, and never repeats the weekday.
    public func detail(today: Day, calendar: Calendar = .current) -> String {
        if self == today || self == today.adding(-1, in: calendar) { return date(calendar: calendar) }
        if isEarlierThisWeek(than: today, calendar: calendar) { return start(in: calendar).formatted(Self.style(calendar).day().month(.wide)) }
        return date(calendar: calendar)
    }

    private func isEarlierThisWeek(than today: Day, calendar: Calendar) -> Bool {
        self > today.adding(-7, in: calendar) && self < today.adding(-1, in: calendar)
    }

    private static func style(_ calendar: Calendar) -> Date.FormatStyle {
        Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone)
    }
}

extension DayNotes {
    public func title(today: Day, calendar: Calendar = .current) -> String { day.title(today: today, calendar: calendar) }
    public func date(calendar: Calendar = .current) -> String { day.date(calendar: calendar) }
    public func detail(today: Day, calendar: Calendar = .current) -> String { day.detail(today: today, calendar: calendar) }
}
