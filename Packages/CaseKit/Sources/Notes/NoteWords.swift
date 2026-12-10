import CaseCore
import Foundation

extension DayNotes {
    public func title(today: Day, calendar: Calendar = .current) -> String {
        if day == today { return "Today" }
        if day == today.adding(-1, in: calendar) { return "Yesterday" }
        if day > today.adding(-7, in: calendar), day < today { return day.start(in: calendar).formatted(Self.weekday(calendar)) }
        return date(calendar: calendar)
    }

    public func date(calendar: Calendar = .current) -> String {
        day.start(in: calendar).formatted(Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).weekday(.wide).day().month(.wide))
    }

    private static func weekday(_ calendar: Calendar) -> Date.FormatStyle {
        Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).weekday(.wide)
    }
}
