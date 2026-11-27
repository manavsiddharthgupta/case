import Foundation
@testable import Reminders
import Testing

/// A pretend Mac: a clock, a Downloads folder and Messages replies the test controls.
private final class World: @unchecked Sendable {
    var now: Date
    var files: [ArrivedFile] = []
    /// nil means Messages can't be read.
    var replied: Bool? = false
    var replyChecks: [(address: String, since: Date)] = []
    var replyDelay: Duration = .zero
    let file = FileManager.default.temporaryDirectory.appending(path: "reminders-\(UUID().uuidString).json")
    var calendar = Calendar(identifier: .gregorian)

    init(hour: Int = 14) {
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 27, hour: hour))!
    }

    func book(saved: Bool = false) -> ReminderBook {
        ReminderBook(file: saved ? file : nil, calendar: calendar, now: { [unowned self] in now }) { [unowned self] address, since in
            replyChecks.append((address, since))
            try? await Task.sleep(for: replyDelay)
            return replied
        } downloads: { [unowned self] in files }
    }

    func later(_ minutes: Double) { now += minutes * 60 }
    func time(_ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: now)!
    }
}

struct AppReminderTests {
    @Test func goesOffWhenThatAppOpensOnce() async throws {
        let world = World()
        let book = world.book()
        let reminder = try await book.add("Reply to Priya", when: .appOpens(bundleID: "com.tinyspeck.slackmacgap", name: "Slack"))
        #expect(await book.appOpened("com.google.Chrome").isEmpty)
        #expect(await book.appOpened("com.tinyspeck.slackmacgap") == [ReminderAlert(id: reminder.id, text: "Reply to Priya", detail: "You opened Slack")])
        #expect(await book.appOpened("com.tinyspeck.slackmacgap").isEmpty)
        #expect(await book.check().isEmpty)
    }
}

struct FileReminderTests {
    @Test func goesOffForANewMatchingFile() async throws {
        let world = World()
        let book = world.book()
        try await book.add("Pay the Airtel bill", when: .fileArrives(phrases: ["airtel invoice"]))
        #expect(await book.check().isEmpty)

        world.later(5)
        world.files = [ArrivedFile(name: "Airtel_Invoice-Nov-2026.pdf", created: world.now)]
        let alerts = await book.check()
        #expect(alerts.map(\.detail) == ["Airtel_Invoice-Nov-2026.pdf arrived in Downloads"])
        #expect(await book.check().isEmpty)
    }

    @Test func ignoresOlderFilesAndUnfinishedDownloads() async throws {
        let world = World()
        world.files = [ArrivedFile(name: "invoice-oct.pdf", created: world.now - 3600)]
        let book = world.book()
        try await book.add("Invoice is here", when: .fileArrives(phrases: ["invoice"]))
        world.later(1)
        world.files += [
            ArrivedFile(name: "invoice-nov.pdf.crdownload", created: world.now),
            ArrivedFile(name: "invoice-nov.pdf.download", created: world.now),
            ArrivedFile(name: ".invoice-nov.pdf", created: world.now),
        ]
        #expect(await book.check().isEmpty)
    }

    @Test func twoMatchingFilesStillGiveOneAlert() async throws {
        let world = World()
        let book = world.book()
        try await book.add("Invoice is here", when: .fileArrives(phrases: ["invoice"]))
        world.later(1)
        world.files = [ArrivedFile(name: "invoice-a.pdf", created: world.now), ArrivedFile(name: "invoice-b.pdf", created: world.now)]
        #expect(await book.check().count == 1)
        #expect(await book.check().isEmpty)
    }

    @Test func aFileThatCameWhileCaseWasClosedCounts() async throws {
        let world = World()
        try await world.book(saved: true).add("Invoice is here", when: .fileArrives(phrases: ["invoice"]))
        world.later(60)
        world.files = [ArrivedFile(name: "Invoice.pdf", created: world.now - 1800)]
        #expect(await world.book(saved: true).check().count == 1)
    }

    @Test(arguments: [
        ("airtel invoice", "Airtel_Invoices-Nov.pdf", true),
        ("airtel invoice", "airtel-bill.pdf", false),
        ("invoice", "INVOICE 2026.PDF", true),
        ("receipt", "my-receipts.zip", true),
        ("bill", "billing-summary.pdf", true),
        ("bill", "rebill.pdf", false),
        ("", "anything.pdf", false),
    ])
    func phrasesMatchWholeWordStarts(phrase: String, name: String, matches: Bool) {
        #expect(ArrivedFile(name: name, created: .now).matches(phrase) == matches)
    }

    @Test func needsWordsToWatchFor() async {
        let book = World().book()
        await #expect(throws: ReminderBook.Failure.nothingToWatch) {
            try await book.add("x", when: .fileArrives(phrases: ["", " - "]))
        }
    }
}

struct NoReplyReminderTests {
    private func setUp(_ world: World) async throws -> (ReminderBook, SmartReminder) {
        let book = world.book()
        let reminder = try await book.add("Follow up with Priya", when: .noReply(name: "Priya", address: "+919876543210", at: world.time(21)))
        return (book, reminder)
    }

    @Test func waitsUntilItsTime() async throws {
        let world = World()
        let (book, _) = try await setUp(world)
        world.now = world.time(20, 59)
        #expect(await book.check().isEmpty)
        #expect(world.replyChecks.isEmpty)
    }

    @Test func staysQuietWhenTheyReplied() async throws {
        let world = World()
        let (book, reminder) = try await setUp(world)
        world.replied = true
        world.now = world.time(21)
        #expect(await book.check().isEmpty)
        #expect(await book.reminders.isEmpty)
        #expect(world.replyChecks.map(\.address) == ["+919876543210"])
        #expect(world.replyChecks.first?.since == reminder.created)
    }

    @Test func goesOffWhenTheyHavent() async throws {
        let world = World()
        let (book, _) = try await setUp(world)
        world.now = world.time(21)
        #expect(await book.check().map(\.detail) == ["Priya hasn't replied"])
        #expect(await book.check().isEmpty)
    }

    @Test func goesOffWhenMessagesCantBeChecked() async throws {
        let world = World()
        let (book, _) = try await setUp(world)
        world.replied = nil
        world.now = world.time(21)
        #expect(await book.check().map(\.detail) == ["Case couldn't check Messages"])
    }

    @Test func saysWhenItWasMissed() async throws {
        let world = World()
        let (book, _) = try await setUp(world)
        world.now = world.time(21, 40)
        let detail = try #require(await book.check().first?.detail)
        #expect(detail.hasPrefix("Missed at 9:00"))
        #expect(detail.hasSuffix(" · Priya hasn't replied"))

        // Slept through to the next morning: the day is named too.
        let other = World()
        let (nextDay, _) = try await setUp(other)
        other.now = other.time(21) + 11 * 3600
        let missed = try #require(await nextDay.check().first?.detail)
        #expect(missed.hasPrefix("Missed at Fri"), "\(missed)")
        #expect(missed.contains("9:00"))
    }

    @Test func overlappingChecksShowItOnce() async throws {
        let world = World()
        let (book, _) = try await setUp(world)
        world.replyDelay = .milliseconds(100)
        world.now = world.time(21)
        async let first = book.check()
        async let second = book.check()
        async let third = book.appOpened("com.tinyspeck.slackmacgap")
        let total = await first.count + second.count + third.count
        #expect(total == 1)
        #expect(world.replyChecks.count == 1)
    }

    @Test func takenOutWhileCheckingMeansNoAlert() async throws {
        let world = World()
        let (book, reminder) = try await setUp(world)
        world.replyDelay = .milliseconds(100)
        world.now = world.time(21)
        async let alerts = book.check()
        try await Task.sleep(for: .milliseconds(20))
        await book.remove(reminder.id)
        #expect(await alerts.isEmpty)
    }

    @Test func cantBeSetInThePast() async {
        let world = World()
        await #expect(throws: ReminderBook.Failure.inThePast) {
            try await world.book().add("x", when: .noReply(name: "Priya", address: "+91", at: world.time(13)))
        }
    }
}

struct SnoozeAndExpiryTests {
    @Test func snoozeBringsItBackIn10Minutes() async throws {
        let world = World()
        let book = world.book()
        let reminder = try await book.add("Reply to Priya", when: .appOpens(bundleID: "com.slack", name: "Slack"))
        #expect(await book.appOpened("com.slack").count == 1)
        await book.snooze(reminder.id)
        world.later(9)
        #expect(await book.check().isEmpty)
        world.later(1)
        #expect(await book.check().map(\.detail) == ["Snoozed"])
        await book.remove(reminder.id)
        #expect(await book.reminders.isEmpty)
    }

    @Test func snoozedThroughASleepSaysItWasMissed() async throws {
        let world = World()
        let book = world.book()
        let reminder = try await book.add("Reply to Priya", when: .appOpens(bundleID: "com.slack", name: "Slack"))
        _ = await book.appOpened("com.slack")
        await book.snooze(reminder.id)
        world.later(60)
        #expect(try #require(await book.check().first?.detail).hasPrefix("Missed at 2:10"))
    }

    @Test func onlyWaitingRemindersExpireAfter30Days() async throws {
        let world = World()
        let book = world.book()
        try await book.add("Never fires", when: .appOpens(bundleID: "com.nope", name: "Nope"))
        let shown = try await book.add("Shown", when: .appOpens(bundleID: "com.slack", name: "Slack"))
        let snoozed = try await book.add("Snoozed", when: .fileArrives(phrases: ["x"]))
        _ = await book.appOpened("com.slack")
        await book.snooze(snoozed.id)

        world.later(30 * 24 * 60 - 1)
        _ = await book.check()
        #expect(await book.reminders.count == 3)
        world.later(1)
        _ = await book.check()
        #expect(await book.reminders.map(\.id).sorted() == [shown.id, snoozed.id].sorted())
    }
}

struct TimedReminderTests {
    @Test func goesOffAtItsTimeWithItsDetail() async throws {
        let world = World()
        let book = world.book()
        try await book.add("Due today", when: .at(world.time(14, 30), detail: "Pay Airtel bill · Send deck"))
        #expect(await book.check().isEmpty)
        world.now = world.time(14, 30)
        #expect(await book.check().map(\.detail) == ["Pay Airtel bill · Send deck"])
    }
}

struct SavingTests {
    @Test func whatWasShowingComesBackAfterARestart() async throws {
        let world = World()
        let book = world.book(saved: true)
        let shown = try await book.add("Reply to Priya", when: .appOpens(bundleID: "com.slack", name: "Slack"))
        let waiting = try await book.add("Invoice", when: .fileArrives(phrases: ["invoice"]))
        _ = await book.appOpened("com.slack")

        let reopened = world.book(saved: true)
        #expect(await reopened.unfinished() == [ReminderAlert(id: shown.id, text: "Reply to Priya", detail: "You opened Slack")])
        #expect(await reopened.reminders.first { $0.id == waiting.id }?.state == .waiting)
        await reopened.remove(shown.id)
        #expect(await world.book(saved: true).unfinished().isEmpty)
    }

    @Test func aBrokenFileStartsEmpty() async throws {
        let world = World()
        try Data("{ not json".utf8).write(to: world.file)
        let book = world.book(saved: true)
        #expect(await book.reminders.isEmpty)
        try await book.add("Works again", when: .appOpens(bundleID: "com.slack", name: "Slack"))
        #expect(await world.book(saved: true).reminders.count == 1)
    }
}

struct MorningTests {
    @Test func onceADayFrom9() async throws {
        let world = World(hour: 8)
        let book = world.book(saved: true)
        #expect(await !book.startMorning())
        world.now = world.time(9)
        #expect(await book.startMorning())
        #expect(await !book.startMorning())
        #expect(await !world.book(saved: true).startMorning())

        world.later(24 * 60)
        #expect(await book.startMorning())
    }

    @Test func wakingAfter9StillCounts() async {
        let world = World(hour: 13)
        #expect(await world.book().startMorning())
    }

    @Test func overlappingChecksGetOneMorning() async {
        let world = World()
        let book = world.book()
        async let first = book.startMorning()
        async let second = book.startMorning()
        let both = await [first, second]
        #expect(both.filter { $0 }.count == 1)
    }
}
