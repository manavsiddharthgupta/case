import Foundation
@testable import Hands
import Testing

/// Dates are typed box by box, so the order of the boxes decides which digits go where.
struct DatePartsTests {
    @Test func chromeNamesItsBoxes() {
        #expect(DateParts.order(labels: ["Day Date of birth", "Month Date of birth", "Year Date of birth"]) == [.day, .month, .year])
        #expect(DateParts.order(labels: ["Month Start", "Day Start", "Year Start"]) == [.month, .day, .year])
    }

    @Test(arguments: [
        ("en_IN", [DateParts.Part.day, .month, .year]),
        ("en_GB", [.day, .month, .year]),
        ("en_US", [.month, .day, .year]),
        ("ja_JP", [.year, .month, .day]),
    ])
    func unnamedBoxesFollowTheMacsOrder(_ locale: String, _ order: [DateParts.Part]) {
        #expect(DateParts.order(labels: ["Tag", "Monat", "Jahr"], locale: Locale(identifier: locale)) == order)
        #expect(DateParts.order(labels: ["Day", "Day", "Year"], locale: Locale(identifier: locale)) == order, "the same name twice can't be right")
    }

    @Test func digitsArePaddedForEachBox() {
        #expect(DateParts.digits(year: 1995, month: 4, day: 12, order: [.day, .month, .year]) == "12041995")
        #expect(DateParts.digits(year: 1995, month: 4, day: 2, order: [.month, .day, .year]) == "04021995")
        #expect(DateParts.digits(year: 2026, month: 12, day: 31, order: [.year, .month, .day]) == "20261231")
    }
}
