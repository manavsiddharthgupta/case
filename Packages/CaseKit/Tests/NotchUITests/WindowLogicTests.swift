import CaseCore
import Foundation
@testable import NotchUI
import Testing

/// The window's rules that aren't drawing: how old a chat reads, what a search finds, what comes back after a hint,
/// and how a saved chat comes back.
struct WindowLogicTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar
    }

    private let now = try! Date("2026-12-03T14:30:00+05:30", strategy: .iso8601)
    private func ago(_ seconds: TimeInterval) -> String { ChatRow.when(now.addingTimeInterval(-seconds), now: now, calendar: calendar) }

    @Test func howOldAChatReads() {
        #expect(ago(0) == "now")
        #expect(ago(59) == "now")
        #expect(ago(60) == "1m")
        #expect(ago(59 * 60) == "59m")
        #expect(ago(2 * 3600) == "2h")
        #expect(ago(20 * 3600) == "Yday", "last night, though under a day ago")
        #expect(ago(-300) == "now", "a clock set back doesn't make a chat from the future")
        #expect(!ago(3 * 86400).contains(" "), "a weekday this week")
        #expect(ago(10 * 86400).contains("Nov"))
    }

    private let days = [
        NoteDay(id: "1", title: "Today", date: "Thursday", summary: nil, notes: [
            NoteRow(id: "a", time: "14:05", text: "Airtel broadband bill, due 10 Dec.", tag: "Bill", amount: "₹649", from: "Downloads"),
            NoteRow(id: "b", time: "09:41", text: "Lunch at the Café"),
        ]),
        NoteDay(id: "2", title: "Yesterday", date: "Wednesday", summary: "Mostly the PMS assistant.", notes: [
            NoteRow(id: "c", time: "18:12", text: "BESCOM electricity bill paid.", tag: "Payment"),
        ]),
    ]

    @Test func anEmptySearchShowsEverything() {
        #expect(NotesPage.matching(days, "") == days)
        #expect(NotesPage.matching(days, "   \n") == days)
    }

    @Test func everyWordHasToMatchSomewhereInTheNote() {
        #expect(NotesPage.matching(days, "airtel bill").flatMap(\.notes).map(\.id) == ["a"])
        #expect(NotesPage.matching(days, "bill downloads").flatMap(\.notes).map(\.id) == ["a"], "a word can be in the tag or source")
        #expect(NotesPage.matching(days, "airtel bescom").isEmpty)
    }

    @Test func caseAndAccentsDontMatter() {
        #expect(NotesPage.matching(days, "AIRTEL").flatMap(\.notes).map(\.id) == ["a"])
        #expect(NotesPage.matching(days, "cafe").flatMap(\.notes).map(\.id) == ["b"])
    }

    @Test func aMatchingSummaryKeepsItsDay() {
        let found = NotesPage.matching(days, "pms")
        #expect(found.map(\.id) == ["2"])
        #expect(found.first?.notes.isEmpty == true)
        #expect(found.first?.summary != nil)
    }

    @Test func aSummaryThatDoesntMatchIsLeftOutOfAMatchingDay() {
        let found = NotesPage.matching(days, "bescom")
        #expect(found.first?.summary == nil)
        #expect(found.first?.notes.map(\.id) == ["c"])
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
            ChatLog.Turn(id: "t", question: "Q", asked: .now, answer: "A", steps: ["Searching your notes"], status: status)
        }
        #expect(Exchange(turn(.done)).status == .done)
        #expect(Exchange(turn(.stopped)).status == .stopped)
        #expect(Exchange(turn(.unfinished)).status == .stopped, "Case quit mid-answer: it isn't still working")
        #expect(Exchange(turn(.failed("No network"))).status == .failed("No network"))
        #expect(Exchange(turn(.done)).answer == "A")
        #expect(Exchange(turn(.done)).steps == ["Searching your notes"])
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
}
