import Foundation

/// Dates the way a person says them in a list: "Today, 6:00 PM", "Tomorrow", "Fri 5 Dec, 9:00 AM".
public enum FriendlyDate {
    /// A date set without a time (midnight exactly) leaves the time out.
    public static func day(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.hour, .minute, .second], from: date)
        let hasTime = parts.hour != 0 || parts.minute != 0 || parts.second != 0
        let time = hasTime ? ", " + date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, calendar: calendar,
                                                                    timeZone: calendar.timeZone)) : ""
        let today = calendar.startOfDay(for: now)
        let days = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: date)).day ?? 0
        switch days {
        case 0: return "Today" + time
        case 1: return "Tomorrow" + time
        case -1: return "Yesterday" + time
        default:
            var style = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).weekday(.abbreviated).day().month(.abbreviated)
            if calendar.component(.year, from: date) != calendar.component(.year, from: now) { style = style.year() }
            return date.formatted(style) + time
        }
    }

    /// Just the time, like "6:00 PM".
    public static func time(_ date: Date, calendar: Calendar = .current) -> String {
        date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, calendar: calendar, timeZone: calendar.timeZone))
    }
}
