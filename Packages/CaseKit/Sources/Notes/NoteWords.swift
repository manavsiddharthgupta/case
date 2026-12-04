import CaseCore
import Foundation

extension DayNotes {
    /// "Today", "Yesterday", the weekday within the last week, then the date.
    public func title(today: Day, calendar: Calendar = .current) -> String {
        if day == today { return "Today" }
        if day == today.adding(-1, in: calendar) { return "Yesterday" }
        if day > today.adding(-7, in: calendar), day < today { return day.start(in: calendar).formatted(Self.weekday(calendar)) }
        return date(calendar: calendar)
    }

    /// Like "Thursday, 3 December".
    public func date(calendar: Calendar = .current) -> String {
        day.start(in: calendar).formatted(Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).weekday(.wide).day().month(.wide))
    }

    private static func weekday(_ calendar: Calendar) -> Date.FormatStyle {
        Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).weekday(.wide)
    }
}

extension Entry {
    /// The record's kind as a tag, like "Bill".
    public var tag: String? {
        guard let kind = record?.kind.trimmingCharacters(in: .whitespaces), !kind.isEmpty else { return nil }
        return kind.prefix(1).uppercased() + kind.dropFirst()
    }

    /// Like "₹649". Rupees when the currency isn't known, as most of what Case notes is.
    public var amountText: String? {
        guard let record, let amount = record.amount else { return nil }
        let code = record.currency?.trimmingCharacters(in: .whitespaces).uppercased()
        return amount.formatted(.currency(code: code?.count == 3 ? code! : "INR").precision(.fractionLength(0...2)))
    }

    /// Where it was noted from, without the window's title: "Downloads — Airtel invoice.pdf" is "Downloads".
    public var origin: String? {
        guard let source else { return nil }
        let app = source.split(separator: "—", maxSplits: 1, omittingEmptySubsequences: false).first?
            .trimmingCharacters(in: .whitespaces) ?? ""
        return app.isEmpty ? nil : app
    }
}
