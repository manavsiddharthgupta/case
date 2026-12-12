import CaseCore
import Foundation
@testable import NotchUI
import Testing

struct WindowLogicTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar
    }

    private let now = try! Date("2026-12-03T14:30:00+05:30", strategy: .iso8601)
    private func ago(_ seconds: TimeInterval) -> String { ChatRow.group(now.addingTimeInterval(-seconds), now: now, calendar: calendar) }

    @Test func whichGroupAChatGoesIn() {
        #expect(ago(0) == "Today")
        #expect(ago(14 * 3600) == "Today", "early this morning")
        #expect(ago(-300) == "Today", "a clock set back doesn't make a chat from the future")
        #expect(ago(15 * 3600) == "Yesterday", "last night, though under a day ago")
        #expect(ago(3 * 86400) == "Previous 7 days")
        #expect(ago(10 * 86400) == "Previous 30 days")
        #expect(ago(40 * 86400) == "October")
        #expect(ago(400 * 86400) == "October 2025")
    }

    @Test func chatsAreGroupedInOrder() {
        func chat(_ id: String, _ seconds: TimeInterval) -> ChatLog.Chat {
            ChatLog.Chat(id: id, turns: [.init(id: id, question: id, asked: now.addingTimeInterval(-seconds), status: .done)])
        }
        let groups = ChatRow.groups([chat("a", 60), chat("b", 3600), chat("c", 86400), chat("d", 3 * 86400), chat("e", 4 * 86400)],
                                    now: now, calendar: calendar)
        #expect(groups.map(\.title) == ["Today", "Yesterday", "Previous 7 days"])
        #expect(groups.map { $0.chats.map(\.id) } == [["a", "b"], ["c"], ["d", "e"]])
    }

    private let days = [
        NoteDay(id: "1", title: "Today", date: "Thursday", notes: [
            NoteRow(id: "a", time: "14:05", text: "Airtel broadband bill, due 10 Dec.", project: "Home", file: "airtel.pdf"),
            NoteRow(id: "b", time: "09:41", text: "Lunch at the Café"),
        ]),
        NoteDay(id: "2", title: "Yesterday", date: "Wednesday", notes: [
            NoteRow(id: "c", time: "18:12", text: "Keycloak vs Auth0 compared", project: "Auth suite", link: URL(string: "https://www.auth0.com/x")),
            NoteRow(id: "d", time: "11:00", text: "Plan the auth layer", project: "Auth suite", reminder: "R-1"),
        ]),
    ]

    @Test func anEmptySearchShowsEverything() {
        #expect(NotesPage.matching(days, "") == days)
        #expect(NotesPage.matching(days, "   \n") == days)
    }

    @Test func everyWordHasToMatchSomewhereInTheNote() {
        #expect(NotesPage.matching(days, "airtel bill").flatMap(\.notes).map(\.id) == ["a"])
        #expect(NotesPage.matching(days, "bill home").flatMap(\.notes).map(\.id) == ["a"], "a word can be in the project")
        #expect(NotesPage.matching(days, "auth0.com").flatMap(\.notes).map(\.id) == ["c"], "or the site")
        #expect(NotesPage.matching(days, "airtel keycloak").isEmpty)
    }

    @Test func caseAndAccentsDontMatter() {
        #expect(NotesPage.matching(days, "AIRTEL").flatMap(\.notes).map(\.id) == ["a"])
        #expect(NotesPage.matching(days, "cafe").flatMap(\.notes).map(\.id) == ["b"])
    }

    @Test func aProjectChipKeepsOnlyItsNotes() {
        #expect(NotesPage.filtered(days, "Auth suite").map(\.id) == ["2"])
        #expect(NotesPage.filtered(days, nil) == days)
    }

    @Test func aSiteIsShownWithoutWww() {
        #expect(days[1].notes[0].site == "auth0.com")
        #expect(days[1].notes[1].site == nil)
    }

    @Test func whatComesBackAfterTyping() {
        let hint = NotchModel.Mode.hint("Didn't catch that.")
        #expect(NotchModel.Mode.toComeBackTo(from: .conversation, before: .resting) == .conversation)
        #expect(NotchModel.Mode.toComeBackTo(from: .resting, before: .conversation) == .resting)
        #expect(NotchModel.Mode.toComeBackTo(from: hint, before: .conversation) == .conversation, "a hint isn't a place to return to")
        #expect(NotchModel.Mode.toComeBackTo(from: .typing, before: .conversation) == .conversation)
        #expect(NotchModel.Mode.toComeBackTo(from: .listening, before: .resting) == .resting)
    }

    @Test func twoHintsInARowStillComeBackToTheChat() {
        var back = NotchModel.Mode.toComeBackTo(from: .conversation, before: .resting)
        back = NotchModel.Mode.toComeBackTo(from: .hint("Didn't catch that."), before: back)
        back = NotchModel.Mode.toComeBackTo(from: .hint("Didn't catch that."), before: back)
        #expect(back == .conversation)
    }

    @Test func aSavedChatComesBackAsItEnded() {
        func turn(_ status: ChatLog.Turn.Status) -> ChatLog.Turn {
            ChatLog.Turn(id: "t", question: "Q", asked: .now, parts: [.step(Step(id: "s", name: "search_notes", label: "Searching your notes",
                                                                                  state: .done)), .text("A")], status: status)
        }
        #expect(Exchange(turn(.done)).status == .done)
        #expect(Exchange(turn(.stopped)).status == .stopped)
        #expect(Exchange(turn(.unfinished)).status == .stopped, "Case quit mid-answer: it isn't still working")
        #expect(Exchange(turn(.failed("No network"))).status == .failed("No network"))
        #expect(Exchange(turn(.done)).answer == "A")
        #expect(Exchange(turn(.done)).parts.steps.map(\.label) == ["Searching your notes"])
        #expect(Exchange(turn(.done)).step == nil)
    }

    // MARK: A meeting's notes, changed

    @Test func onlyWhatAChangeWroteIsLit() {
        let before = MeetingRow(id: "m", title: "Cardbook sync", app: nil, start: now, time: "2:00 PM", duration: "24 min",
                                summary: "PostHog is in Cardbook.",
                                sections: [.init("Analytics", ["Events on Cardbook buttons", "Funnels later"])],
                                actions: [.init("Fix the cart routes", id: "a1"), .init("Make Cardbook templates", id: "a2")])
        var after = before
        after.title = "Cartbook sync"
        after.sections = [.init("Analytics", ["Events on Cartbook buttons", "Funnels later"])]
        after.actions = [.init("Fix the cart routes", id: "a1")]
        #expect(after.newlyWritten(since: before) == ["Cartbook sync", "Events on Cartbook buttons"],
                "what stayed isn't lit, and what was taken out can't be")
        #expect(before.newlyWritten(since: before).isEmpty)
    }

    @Test func chatGroupsHaveClearEdges() {
        #expect(ago(6 * 86400) == "Previous 7 days")
        #expect(ago(7 * 86400) == "Previous 30 days")
        #expect(ago(29 * 86400) == "Previous 30 days")
        #expect(ago(30 * 86400) == "November")
    }

    @Test func chatsOutOfOrderStillShareAGroup() {
        func chat(_ id: String, _ seconds: TimeInterval) -> ChatLog.Chat {
            ChatLog.Chat(id: id, turns: [.init(id: id, question: id, asked: now.addingTimeInterval(-seconds), status: .done)])
        }
        let groups = ChatRow.groups([chat("a", 60), chat("b", 3 * 86400), chat("c", 120)], now: now, calendar: calendar)
        #expect(groups.map(\.title) == ["Today", "Previous 7 days"])
        #expect(groups.first?.chats.map(\.id) == ["a", "c"])
    }

    @Test func aChatFromLastYearSaysTheYear() throws {
        let newYear = try Date("2027-01-03T10:00:00+05:30", strategy: .iso8601)
        #expect(ChatRow.group(try Date("2026-12-30T10:00:00+05:30", strategy: .iso8601), now: newYear, calendar: calendar) == "Previous 7 days")
        #expect(ChatRow.group(try Date("2026-11-20T10:00:00+05:30", strategy: .iso8601), now: newYear, calendar: calendar) == "November 2026")
    }

    @Test func yesterdayHoldsAcrossAClockChange() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        let now = try Date("2026-03-09T10:00:00-04:00", strategy: .iso8601)
        #expect(ChatRow.group(try Date("2026-03-08T01:00:00-05:00", strategy: .iso8601), now: now, calendar: calendar) == "Yesterday")
    }

    @Test func meetingsFromDifferentYearsAreDifferentGroups() throws {
        func meeting(_ id: String, _ start: String) throws -> MeetingRow {
            MeetingRow(id: id, title: id, app: nil, start: try Date(start, strategy: .iso8601), time: "", duration: "")
        }
        let groups = MeetingsPage.groups([try meeting("a", "2026-11-01T10:00:00+05:30"), try meeting("b", "2025-11-01T10:00:00+05:30"),
                                          try meeting("c", "2026-11-01T18:00:00+05:30")], now: now, calendar: calendar)
        #expect(groups.count == 2)
        #expect(Set(groups.map(\.title)).count == 2)
        #expect(groups.first?.meetings.map(\.id) == ["a", "c"])
        #expect(groups.last?.title.contains("2025") == true)
    }

    @Test func searchIgnoresCaseAccentsAndSpaces() {
        let people = [PersonRow(id: "jose", name: "José", note: "Neighbour."), PersonRow(id: "priya", name: "Priya", note: "Sister.")]
        #expect(MemoryPage.people(people, matching: "  JOSE ").map(\.id) == ["jose"])
        #expect(MemoryPage.people(people, matching: "   ") == people)
        #expect(MemoryPage.people(people, matching: "nobody").isEmpty)
        #expect(NotesPage.matching(days, "  CAFE ").flatMap(\.notes).map(\.id) == ["b"])
    }

    @Test func aProjectThatIsGoneShowsNothing() {
        #expect(NotesPage.filtered(days, "Nope").isEmpty)
    }
}

@MainActor
struct ForgetTests {
    @Test func forgetHappensAfterTheUndoTime() async throws {
        let window = WindowModel()
        window.undoFor = .milliseconds(50)
        var forgot: [String] = []
        window.onForgetPerson = { forgot.append($0) }
        window.forget("priya")
        #expect(window.removing[.person("priya")] != nil)
        try await waitUntil { !forgot.isEmpty }
        #expect(forgot == ["priya"])
        #expect(window.removing.isEmpty)
    }

    @Test func undoKeepsThePerson() async throws {
        let window = WindowModel()
        window.undoFor = .milliseconds(50)
        var forgot: [String] = []
        window.onForgetPerson = { forgot.append($0) }
        window.forget("priya")
        window.undo(.person("priya"))
        try await Task.sleep(for: .milliseconds(200))
        #expect(forgot.isEmpty)
    }

    @Test func forgettingAgainAfterUndoWaitsTheFullTime() async throws {
        let window = WindowModel()
        window.undoFor = .milliseconds(150)
        var forgot: [String] = []
        window.onForgetPerson = { forgot.append($0) }
        window.forget("priya")
        try await Task.sleep(for: .milliseconds(100))
        window.undo(.person("priya"))
        window.forget("priya")
        try await Task.sleep(for: .milliseconds(100))
        #expect(forgot.isEmpty, "the first timer must not forget early")
        try await waitUntil { !forgot.isEmpty }
        #expect(forgot == ["priya"])
    }

    @Test func clearingAnAppWaitsForUndoToo() async throws {
        let window = WindowModel()
        window.undoFor = .milliseconds(50)
        window.openApp = "chrome"
        var cleared: [String] = []
        window.onClearApp = { cleared.append($0) }
        window.clearApp("chrome")
        #expect(window.openApp == nil)
        #expect(cleared.isEmpty)
        try await waitUntil { !cleared.isEmpty }
        #expect(cleared == ["chrome"])
        window.clearApp("chrome")
        window.undo(.app("chrome"))
        try await Task.sleep(for: .milliseconds(150))
        #expect(cleared == ["chrome"], "undo keeps the note")
    }

    private func waitUntil(_ done: () -> Bool) async throws {
        for _ in 0..<200 where !done() { try await Task.sleep(for: .milliseconds(10)) }
    }

    @Test func forgettingTheOpenPersonClosesThem() {
        let window = WindowModel()
        window.openPerson = "priya"
        window.forget("devansh")
        #expect(window.openPerson == "priya")
        window.forget("priya")
        #expect(window.openPerson == nil)
    }
}
