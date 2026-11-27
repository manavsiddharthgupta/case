import Foundation
@testable import Notes
@testable import Tools
import Testing

struct NoteToolsTests {
    private let calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar
    }()

    private func entry(_ id: String, _ text: String, _ record: Record? = nil, day: String = "2026-11-27") -> Entry {
        Entry(id: id, at: Day(day)!.at(hour: 14, minute: 5, in: calendar), text: text, record: record)
    }

    @Test func totalsKeepCurrenciesApart() {
        let records = [
            entry("a", "Flight", Record(kind: "booking", amount: 6240, currency: "INR", merchant: "IndiGo")),
            entry("b", "Groceries", Record(kind: "purchase", amount: Decimal(string: "899.50"), currency: "INR", merchant: "BigBasket")),
            entry("c", "Claude", Record(kind: "payment", amount: 20, currency: "USD", merchant: "Anthropic")),
            entry("d", "Call the bank", Record(kind: "task")),
        ]
        let text = NoteTools.summary(of: records, groupedBy: "kind", calendar: calendar)
        let total = text.split(separator: "\n").first { $0.hasPrefix("Total: ") } ?? ""
        #expect(total.contains("7,139.50"))
        #expect(total.contains("20.00"))
        #expect(text.hasPrefix("4 records:\n"))
        #expect(text.contains("- task: no amounts (1)"))
    }

    @Test func linesCarryIdsAndRecordDetails() {
        let line = NoteTools.line(
            entry("a1b2c3d4", "Booked a flight to Delhi", Record(kind: "booking", happens: Day("2026-12-12"), merchant: "IndiGo")),
            withDay: false, calendar: calendar
        )
        #expect(line.hasPrefix("[a1b2c3d4] "))
        #expect(line.hasSuffix("· Booked a flight to Delhi (booking · IndiGo · happens 12 Dec)"))
    }
}
