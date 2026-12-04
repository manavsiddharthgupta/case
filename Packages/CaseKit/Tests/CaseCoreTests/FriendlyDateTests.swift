@testable import CaseCore
import Foundation
import Testing

/// Reminder and note dates, as words: the day's name, and the time only when one was set.
struct FriendlyDateTests {
    private func calendar(_ zone: String = "Asia/Kolkata") -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    private func at(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }
    private let now = try! Date("2026-12-03T14:30:00+05:30", strategy: .iso8601)

    @Test func todayWithATimeSaysTheTime() {
        let date = at("2026-12-03T18:00:00+05:30")
        #expect(FriendlyDate.day(date, now: now, calendar: calendar()) == "Today, " + FriendlyDate.time(date, calendar: calendar()))
    }

    @Test func aDateSetWithoutATimeLeavesTheTimeOut() {
        #expect(FriendlyDate.day(at("2026-12-03T00:00:00+05:30"), now: now, calendar: calendar()) == "Today")
        #expect(FriendlyDate.day(at("2026-12-04T00:00:00+05:30"), now: now, calendar: calendar()) == "Tomorrow")
    }

    @Test func aMinuteEitherSideOfMidnightIsADifferentDay() {
        #expect(FriendlyDate.day(at("2026-12-03T23:59:00+05:30"), now: now, calendar: calendar()).hasPrefix("Today, "))
        #expect(FriendlyDate.day(at("2026-12-04T00:01:00+05:30"), now: now, calendar: calendar()).hasPrefix("Tomorrow, "))
        #expect(FriendlyDate.day(at("2026-12-02T23:59:00+05:30"), now: now, calendar: calendar()).hasPrefix("Yesterday, "))
    }

    @Test func theDayIsTheMacsNotUTCs() {
        // 20:00 UTC on the 3rd is already the 4th in India.
        #expect(FriendlyDate.day(at("2026-12-03T20:00:00Z"), now: now, calendar: calendar()).hasPrefix("Tomorrow, "))
    }

    @Test func laterThisYearHasNoYearButNextYearDoes() {
        let later = FriendlyDate.day(at("2026-12-20T09:00:00+05:30"), now: now, calendar: calendar())
        let nextYear = FriendlyDate.day(at("2027-01-20T09:00:00+05:30"), now: now, calendar: calendar())
        #expect(!later.contains("2026"))
        #expect(nextYear.contains("2027"))
    }

    @Test func aDayWhenTheClocksChangeIsStillToday() {
        let newYork = calendar("America/New_York")
        let morning = at("2026-11-01T01:30:00-04:00")
        let evening = at("2026-11-01T20:00:00-05:00")
        #expect(FriendlyDate.day(evening, now: morning, calendar: newYork).hasPrefix("Today, "))
    }

    @Test func secondsPastMidnightCountAsATime() {
        #expect(FriendlyDate.day(at("2026-12-03T00:00:30+05:30"), now: now, calendar: calendar()).hasPrefix("Today, "))
    }
}
