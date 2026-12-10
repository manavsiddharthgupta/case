import Foundation
import Hands
import Testing

struct AppleRemindersTests {
    private let calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    @Test func aDayWithNoTimeIsLateOnlyOnceItsOver() {
        let today = AppleReminders.Item(id: "a", title: "Pay rent", due: date(11, 0), isAllDay: true)
        #expect(!today.isLate(at: date(11, 20), calendar: calendar))
        #expect(today.isLate(at: date(12, 0), calendar: calendar))
    }

    @Test func aTimedReminderIsLateOnceItsTimePasses() {
        let call = AppleReminders.Item(id: "a", title: "Call the CA", due: date(11, 18))
        #expect(!call.isLate(at: date(11, 17), calendar: calendar))
        #expect(call.isLate(at: date(11, 19), calendar: calendar))
        var done = call
        done.isDone = true
        #expect(!done.isLate(at: date(12, 9), calendar: calendar))
        #expect(!AppleReminders.Item(id: "b", title: "Someday").isLate(at: date(12, 9), calendar: calendar))
    }
}
