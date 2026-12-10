import Foundation
@testable import Notes
import Testing

struct NoteWordsTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar
    }

    private let today = Day("2026-12-03")!

    private func title(_ offset: Int) -> String {
        DayNotes(day: today.adding(offset, in: calendar), entries: [], summary: nil).title(today: today, calendar: calendar)
    }

    @Test func dayTitles() {
        #expect(title(0) == "Today")
        #expect(title(-1) == "Yesterday")
        #expect(title(-2) == "Tuesday")
        #expect(title(-6) == "Friday")
        #expect(title(-7) == DayNotes(day: today.adding(-7, in: calendar), entries: [], summary: nil).date(calendar: calendar),
                "a week ago is a date, or it'd read as this Thursday")
        #expect(title(1) == DayNotes(day: today.adding(1, in: calendar), entries: [], summary: nil).date(calendar: calendar),
                "a future day is never just a weekday")
    }

    @Test func theDateSpellsOutTheDay() {
        let date = DayNotes(day: today, entries: [], summary: nil).date(calendar: calendar)
        #expect(date.contains("Thursday"))
        #expect(date.contains("December"))
        #expect(date.contains("3"))
    }
}
