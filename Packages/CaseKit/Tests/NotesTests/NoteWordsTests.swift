import Foundation
@testable import Notes
import Testing

/// How a day of notes and each note are labelled in the window.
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

    private func entry(_ record: Record? = nil, source: String? = nil) -> Entry {
        Entry(id: "e", at: .now, text: "A note", record: record, source: source)
    }

    @Test func tags() {
        #expect(entry(Record(kind: "bill")).tag == "Bill")
        #expect(entry(Record(kind: "  ")).tag == nil)
        #expect(entry().tag == nil)
    }

    @Test func amounts() {
        #expect(entry(Record(kind: "bill", amount: 649)).amountText?.contains("649") == true)
        #expect(entry(Record(kind: "bill", amount: 649)).amountText?.contains("₹") == true, "rupees when the currency isn't known")
        #expect(entry(Record(kind: "bill", amount: 12, currency: "usd")).amountText?.contains("$") == true)
        #expect(entry(Record(kind: "bill", amount: 12, currency: "rupees")).amountText?.contains("₹") == true)
        #expect(entry(Record(kind: "bill", amount: Decimal(string: "649.5"))).amountText?.contains("649.5") == true)
        #expect(entry(Record(kind: "bill")).amountText == nil)
        #expect(entry().amountText == nil)
    }

    @Test func origins() {
        #expect(entry(source: "Downloads — Airtel invoice Nov.pdf").origin == "Downloads")
        #expect(entry(source: "Chrome — IndiGo — booking").origin == "Chrome")
        #expect(entry(source: "WhatsApp").origin == "WhatsApp")
        #expect(entry(source: "   ").origin == nil)
        #expect(entry(source: " — untitled").origin == nil)
        #expect(entry().origin == nil)
    }
}
