import Foundation
import Hands
import Notes
@testable import Tools
import Testing

struct ReminderDaysTests {
    private let calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar
    }()

    private func at(_ day: String, _ hour: Int, _ minute: Int = 0) -> Date { Day(day)!.at(hour: hour, minute: minute, in: calendar) }

    private func item(_ id: String, made: Date?, due: Date? = nil, done: Bool = false) -> AppleReminders.Item {
        AppleReminders.Item(id: id, title: id, due: due, isDone: done, created: made)
    }

    @Test func remindersGroupByTheDayTheyWereMadeNewestFirst() {
        let groups = ReminderDays.grouped([
            item("old", made: at("2026-12-07", 9)),
            item("today", made: at("2026-12-11", 14)),
            item("yesterday", made: at("2026-12-10", 8)),
            item("today too", made: at("2026-12-11", 9)),
        ], calendar: calendar)
        #expect(groups.map(\.day) == [Day("2026-12-11"), Day("2026-12-10"), Day("2026-12-07")])
        #expect(groups.map { $0.items.map(\.id) } == [["today", "today too"], ["yesterday"], ["old"]])
    }

    @Test func theDueDateDoesntDecideTheGroup() {
        let groups = ReminderDays.grouped([item("logo API", made: at("2026-12-11", 14), due: at("2026-12-25", 17))], calendar: calendar)
        #expect(groups.first?.day == Day("2026-12-11"))
    }

    @Test func midnightIsTheLineInTheUsersTimeZone() {
        let groups = ReminderDays.grouped([
            item("late", made: at("2026-12-10", 23, 59)),
            item("early", made: at("2026-12-11", 0, 1)),
        ], calendar: calendar)
        #expect(groups.map { $0.items.map(\.id) } == [["early"], ["late"]])
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let inUTC = ReminderDays.grouped([item("late", made: at("2026-12-10", 23, 59)), item("early", made: at("2026-12-11", 0, 1))], calendar: utc)
        #expect(inUTC.count == 1, "both are on 10 December in UTC")
    }

    @Test func remindersWithNoMadeDateComeLast() {
        let groups = ReminderDays.grouped([item("unknown", made: nil), item("known", made: at("2026-01-01", 9)), item("unknown 2", made: nil)],
                                          calendar: calendar)
        #expect(groups.map(\.day) == [Day("2026-01-01"), nil])
        #expect(groups.last?.items.map(\.id) == ["unknown", "unknown 2"])
    }

    @Test func doneOnesStayInTheirDayAfterTheOpenOnes() {
        let day = "2026-12-11"
        let groups = ReminderDays.grouped([
            item("done", made: at(day, 8), done: true),
            item("no time", made: at(day, 9)),
            item("at 6", made: at(day, 10), due: at(day, 18)),
            item("at 5", made: at(day, 11), due: at(day, 17)),
            item("done early", made: at(day, 12), due: at(day, 7), done: true),
        ], calendar: calendar)
        #expect(groups.count == 1)
        #expect(groups[0].items.map(\.id) == ["at 5", "at 6", "no time", "done early", "done"])
    }

    @Test func sameDueTimesKeepTheirOrder() {
        let due = at("2026-12-12", 9)
        let items = (0..<20).map { item("r\($0)", made: at("2026-12-11", 9), due: due) }
        #expect(ReminderDays.grouped(items, calendar: calendar)[0].items.map(\.id) == items.map(\.id))
    }

    @Test func nothingMakesNoGroups() {
        #expect(ReminderDays.grouped([], calendar: calendar).isEmpty)
    }

    @Test func thousandsOfRemindersAcrossTwoYears() {
        let start = Day("2025-01-01")!
        var expected: [Day?: Int] = [:]
        let items = (0..<5000).map { i -> AppleReminders.Item in
            let made: Date? = i % 97 == 0 ? nil : start.adding(i % 730, in: calendar).at(hour: i % 24, minute: i % 60, in: calendar)
            expected[made.map { Day($0, in: calendar) }, default: 0] += 1
            return item("r\(i)", made: made, due: i % 3 == 0 ? nil : at("2027-01-01", i % 24), done: i % 5 == 0)
        }
        let groups = ReminderDays.grouped(items, calendar: calendar)
        #expect(groups.reduce(0) { $0 + $1.items.count } == 5000)
        #expect(Set(groups.flatMap(\.items).map(\.id)).count == 5000, "none lost or shown twice")
        #expect(groups.count == expected.count)
        #expect(groups.allSatisfy { expected[$0.day] == $0.items.count })
        let days = groups.compactMap(\.day)
        #expect(days == days.sorted(by: >), "newest day first")
        #expect(groups.last?.day == nil)
        for group in groups {
            let open = group.items.prefix { !$0.isDone }
            #expect(group.items.dropFirst(open.count).allSatisfy { $0.isDone }, "done ones are all after the open ones")
            let dues = open.compactMap(\.due)
            #expect(dues == dues.sorted())
        }
    }
}

struct DayWordsTests {
    private let calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        calendar.locale = Locale(identifier: "en_GB")
        return calendar
    }()
    private let today = Day("2026-12-11")!

    @Test func headingsSayTodayYesterdayAWeekdayOrTheDate() {
        #expect(today.title(today: today, calendar: calendar) == "Today")
        #expect(Day("2026-12-10")!.title(today: today, calendar: calendar) == "Yesterday")
        #expect(Day("2026-12-07")!.title(today: today, calendar: calendar) == "Monday")
        #expect(Day("2026-12-05")!.title(today: today, calendar: calendar) == "Saturday")
        #expect(Day("2026-12-04")!.title(today: today, calendar: calendar) == Day("2026-12-04")!.date(calendar: calendar), "a week ago is a date")
        #expect(Day("2026-12-12")!.title(today: today, calendar: calendar) == Day("2026-12-12")!.date(calendar: calendar), "so is tomorrow")
    }

    @Test func everyDayOfTheLastWeekIsNamedOnce() {
        let titles = (0..<8).map { today.adding(-$0, in: calendar).title(today: today, calendar: calendar) }
        #expect(titles[0] == "Today" && titles[1] == "Yesterday")
        #expect(titles[2...6].allSatisfy { !$0.contains(" ") }, "two to six days ago is just the weekday")
        #expect(titles[7].contains("4"), "a week ago is a date")
        for back in 2...6 {
            let day = today.adding(-back, in: calendar)
            #expect(day.detail(today: today, calendar: calendar) != day.title(today: today, calendar: calendar))
        }
    }

    @Test func theDetailNeverRepeatsTheWeekday() {
        let monday = Day("2026-12-07")!
        #expect(!monday.detail(today: today, calendar: calendar).contains("Monday"))
        #expect(monday.detail(today: today, calendar: calendar).contains("7"))
        #expect(today.detail(today: today, calendar: calendar) == today.date(calendar: calendar))
        let old = Day("2026-11-27")!
        #expect(old.detail(today: today, calendar: calendar) == old.title(today: today, calendar: calendar), "an old date has nothing to add")
    }
}
