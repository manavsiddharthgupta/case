import Foundation
@testable import NotchUI
import Testing

/// What a day's card on the Notes page shows, and how the cards are grouped.
struct NotePreviewTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        calendar.locale = Locale(identifier: "en_GB")
        return calendar
    }

    private func note(_ id: Int, tag: String? = nil, amount: String? = nil, from: String? = nil) -> NoteRow {
        NoteRow(id: "\(id)", time: "10:0\(id % 10)", text: "Note \(id)", tag: tag, amount: amount, from: from)
    }

    private func day(_ id: String, _ notes: [NoteRow], start: Date?) -> NoteDay {
        NoteDay(id: id, title: id, date: id, summary: nil, notes: notes, start: start)
    }

    private func date(_ text: String) throws -> Date { try Date(text + "T00:00:00+05:30", strategy: .iso8601) }

    @Test func aCardShowsTheNewestThreeAndCountsTheRest() {
        let full = day("d", (1...5).map { note($0) }, start: nil)
        #expect(NotePreview.lead(full).map(\.id) == ["1", "2", "3"])
        #expect(NotePreview.more(full) == 2)
        let short = day("d", [note(1), note(2)], start: nil)
        #expect(NotePreview.lead(short).count == 2)
        #expect(NotePreview.more(short) == 0)
        #expect(NotePreview.more(day("d", [], start: nil)) == 0)
    }

    @Test func recordsAreCountedByKindWithTheirTotal() {
        let notes = [note(1, tag: "Bill", amount: "₹649"), note(2, tag: "Task"), note(3, tag: "Bill", amount: "₹318"), note(4),
                     note(5, tag: "task"), note(6, tag: "Payment", amount: "₹1,00,000"), note(7, tag: "Payment", amount: "₹50,000")]
        let kinds = NotePreview.kinds(day("d", notes, start: nil))
        #expect(kinds.map(\.counted) == ["2 bills", "2 tasks", "2 payments"])
        #expect(kinds.map(\.total) == ["₹967", nil, "₹1,50,000"])
        #expect(NotePreview.kinds(day("d", [note(1, tag: "Ticket")], start: nil)).map(\.counted) == ["1 ticket"])
        #expect(NotePreview.kinds(day("d", [note(1), note(2, tag: "  ")], start: nil)).isEmpty)
    }

    @Test func amountsInDifferentCurrenciesArentAdded() {
        #expect(NotePreview.total(["₹649", "$12"]) == nil)
        #expect(NotePreview.total(["$12.50", "$1"]) == "$13.5")
        #expect(NotePreview.total(["₹649"]) == "₹649")
        #expect(NotePreview.total(["about 5", "₹6"]) == nil)
        #expect(NotePreview.total([]) == nil)
    }

    @Test func pluralsReadRight() {
        #expect(NotePreview.plural("bill") == "bills")
        #expect(NotePreview.plural("pass") == "passes")
        #expect(NotePreview.plural("policy") == "policies")
        #expect(NotePreview.plural("key") == "keys")
    }

    @Test func sourcesAreNamedOnceInOrder() {
        let notes = [note(1, from: "Downloads"), note(2), note(3, from: "WhatsApp"), note(4, from: "Downloads")]
        #expect(NotePreview.sources(day("d", notes, start: nil)) == ["Downloads", "WhatsApp"])
    }

    @Test func theLastSevenDaysAreThisWeekThenMonths() throws {
        let now = try Date("2026-12-03T14:32:00+05:30", strategy: .iso8601)
        let days = [day("a", [], start: try date("2026-12-03")), day("b", [], start: try date("2026-11-27")),
                    day("c", [], start: try date("2026-11-26")), day("d", [], start: try date("2026-11-02")),
                    day("e", [], start: try date("2026-10-30")), day("f", [], start: try date("2025-12-25"))]
        let groups = NotePreview.groups(days, now: now, calendar: calendar)
        #expect(groups.map(\.title) == ["This week", "November", "October", "December 2025"])
        #expect(groups.map { $0.days.map(\.id) } == [["a", "b"], ["c", "d"], ["e"], ["f"]])
    }

    @Test func aDayWithoutADateJoinsTheOneBefore() throws {
        let now = try Date("2026-12-03T14:32:00+05:30", strategy: .iso8601)
        let groups = NotePreview.groups([day("a", [], start: try date("2026-12-02")), day("b", [], start: nil)], now: now, calendar: calendar)
        #expect(groups.map(\.title) == ["This week"])
        #expect(groups[0].days.count == 2)
        #expect(NotePreview.groups([day("x", [], start: nil)], now: now, calendar: calendar).map(\.title) == ["Earlier"])
        #expect(NotePreview.groups([], now: now, calendar: calendar).isEmpty)
    }

    @Test func searchingKeepsOnlyMatchingNotesOnACard() {
        let days = [day("d", [NoteRow(id: "1", time: "", text: "Airtel bill"), NoteRow(id: "2", time: "", text: "Swiggy dosa")], start: nil)]
        let found = NotesPage.matching(days, "airtel")
        #expect(found.first?.notes.map(\.id) == ["1"])
    }
}
