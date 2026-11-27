import Foundation
@testable import Reminders
@testable import Tools
import Testing

struct ReminderToolsTests {
    private let calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))!
    }

    @Test(arguments: [
        ("2026-11-27 18:00", 27, 18, 0),
        ("2026-11-27T18:30", 27, 18, 30),
        ("2026-11-27T18:30:00", 27, 18, 30),
        ("2026-11-30", 30, 9, 0),
        (" 2026-11-28 07:05 ", 28, 7, 5),
    ])
    func readsLocalTimes(text: String, day: Int, hour: Int, minute: Int) {
        #expect(ReminderTools.time(text, calendar: calendar) == date(day, hour, minute))
    }

    @Test(arguments: ["6 pm", "tomorrow", "2026-11-27 25:00", "2026-11-27 18", "2026-13-01", "2026-11-27 18:00 IST", ""])
    func refusesAnythingElse(text: String) {
        #expect(ReminderTools.time(text, calendar: calendar) == nil)
    }

    @Test func describesWhatEachIsWaitingFor() {
        #expect(ReminderTools.waitsFor(.appOpens(bundleID: "com.tinyspeck.slackmacgap", name: "Slack")) == "when Slack opens")
        #expect(ReminderTools.waitsFor(.fileArrives(phrases: ["airtel invoice", "receipt"]))
            == "when a file named “airtel invoice” or “receipt” lands in Downloads")
        #expect(ReminderTools.waitsFor(.noReply(name: "Priya", address: "+91", at: date(27, 21))).hasSuffix(" if Priya hasn't replied"))
    }
}
