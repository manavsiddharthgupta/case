import CaseCore
import Foundation
@testable import Reminders
import Testing

/// How each kind of smart reminder is put into words in the window.
struct SmartReminderWordsTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar
    }

    private let now = try! Date("2026-12-03T14:30:00+05:30", strategy: .iso8601)

    private func reminder(_ trigger: SmartReminder.Trigger, state: SmartReminder.State = .waiting) -> SmartReminder {
        var reminder = SmartReminder(id: "r", text: "Do the thing", trigger: trigger, created: now)
        reminder.state = state
        return reminder
    }

    @Test func anApp() {
        let it = reminder(.appOpens(bundleID: "com.google.Chrome", name: "Google Chrome"))
        #expect(it.kind == .app)
        #expect(it.when(now: now, calendar: calendar) == "When Google Chrome opens")
    }

    @Test func anAppWithNoName() {
        #expect(reminder(.appOpens(bundleID: "x", name: "")).when(now: now, calendar: calendar) == "When the app opens")
    }

    @Test func aFile() {
        let it = reminder(.fileArrives(phrases: ["airtel invoice", "jio bill"]))
        #expect(it.kind == .file)
        #expect(it.when(now: now, calendar: calendar) == "When “airtel invoice” or “jio bill” lands in Downloads")
    }

    @Test func aFileWithNoWordsIsAnyNewFile() {
        #expect(reminder(.fileArrives(phrases: [])).when(now: now, calendar: calendar) == "When a new file lands in Downloads")
        #expect(reminder(.fileArrives(phrases: ["  "])).when(now: now, calendar: calendar) == "When a new file lands in Downloads")
    }

    @Test func noReplyToday() {
        let at = try! Date("2026-12-03T18:00:00+05:30", strategy: .iso8601)
        let it = reminder(.noReply(name: "Saurabh", address: "+91", at: at))
        #expect(it.kind == .reply)
        #expect(it.when(now: now, calendar: calendar) == "At \(FriendlyDate.time(at, calendar: calendar)) if Saurabh hasn't replied")
    }

    @Test func noReplyTomorrowNamesTheDay() {
        let at = try! Date("2026-12-04T09:00:00+05:30", strategy: .iso8601)
        let words = reminder(.noReply(name: "Saurabh", address: "+91", at: at)).when(now: now, calendar: calendar)
        #expect(words == "Tomorrow, \(FriendlyDate.time(at, calendar: calendar)) if Saurabh hasn't replied")
    }

    @Test func noReplyFromSomeoneUnnamed() {
        let at = try! Date("2026-12-03T18:00:00+05:30", strategy: .iso8601)
        #expect(reminder(.noReply(name: "", address: "+91", at: at)).when(now: now, calendar: calendar).hasSuffix("if they haven't replied"))
    }

    @Test func states() {
        let until = try! Date("2026-12-03T16:30:00+05:30", strategy: .iso8601)
        #expect(reminder(.fileArrives(phrases: ["x"])).stateText(calendar: calendar) == nil)
        #expect(reminder(.fileArrives(phrases: ["x"]), state: .shown(detail: "d")).stateText(calendar: calendar) == "Showing now")
        #expect(reminder(.fileArrives(phrases: ["x"]), state: .snoozed(until: until)).stateText(calendar: calendar)
            == "Snoozed until " + FriendlyDate.time(until, calendar: calendar))
    }
}
