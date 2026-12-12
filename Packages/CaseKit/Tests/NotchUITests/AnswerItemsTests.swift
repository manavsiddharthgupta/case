import CaseCore
import Foundation
@testable import NotchUI
import Testing

struct AnswerItemsTests {
    private let searches = Step.Count(one: "%d search", many: "%d searches")
    private let messages = Step.Count(one: "sent %d message", many: "sent %d messages", failed: "%d didn't send")

    private func step(_ id: String, _ name: String, app: String?, summary: String? = nil, count: Step.Count? = nil, state: Step.State = .done,
                      outcome: String? = nil, sites: [String]? = nil, card: Step.Card? = nil) -> Step {
        Step(id: id, name: name, app: app, label: "Doing \(name)", state: state, outcome: outcome, summary: summary, count: count, sites: sites,
             card: card)
    }

    private func search(_ id: String, _ query: String, sites: [String] = []) -> Step {
        step(id, "WebSearch", app: "Web", summary: "Searched “\(query)”", count: searches, sites: sites)
    }

    private func shape(_ items: [AnswerItem]) -> [String] {
        items.map { item in
            switch item {
            case .words(let text, _): "words: \(text)"
            case .group(let group): "\(group.app ?? "-"): " + group.phrases.map { ($0.failed ? "!" : "") + $0.text }.joined(separator: ", ")
                + (group.opens ? " ›" : "")
            case .helper(let step): "helper \(step.app ?? "-"): \((step.inner ?? []).count) steps"
            case .working(let step): "working: \(step.label)"
            case .approval(let step): "approval: \(step.approval?.confirmation.title ?? "")"
            case .card(let step): "card: \(step.card?.title ?? "")"
            }
        }
    }

    @Test func oneStepSaysWhatItDidAndSeveralAreCounted() {
        let parts: [AnswerPart] = [
            .step(search("s1", "Mysuru train")),
            .step(search("s2", "16022 time")),
            .step(step("w1", "whatsapp_send", app: "WhatsApp", summary: "Sent to Mom", count: messages, outcome: "sent to Mom")),
            .text("It leaves at 6:40. I told her."),
        ]
        #expect(shape(AnswerItem.items(of: parts, working: false)) == [
            "Web: 2 searches ›", "WhatsApp: sent to Mom", "words: It leaves at 6:40. I told her.",
        ])
    }

    // The line never repeats the steps, and an open line shows each step as one step on its own would read.
    @Test func openingALineShowsEachStepInItsOwnWords() {
        let group = StepGroup(steps: [search("s1", "Mysuru train"), search("s2", "16022 time")])
        #expect(group.steps.map(StepGroup.line) == ["Searched “Mysuru train”", "Searched “16022 time”"])
        let one = StepGroup(steps: [search("s1", "Mysuru train")])
        #expect(!one.opens && one.phrases.map(\.text) == ["searched “Mysuru train”"], "one step: nothing more to show")
    }

    @Test func wordsBetweenStepsSplitThem() {
        let parts: [AnswerPart] = [.step(search("s1", "a")), .text("Looking closer."), .step(search("s2", "b"))]
        #expect(shape(AnswerItem.items(of: parts, working: false)) == ["Web: searched “a”", "words: Looking closer.", "Web: searched “b”"])
    }

    @Test func aStepRunningNowShowsOnItsOwnOnlyWhileWorking() {
        let parts: [AnswerPart] = [.step(step("c1", "browser_open", app: "Chrome", summary: "Opened amazon.in")),
                                   .step(step("c2", "screen_click", app: "Chrome", state: .running))]
        #expect(shape(AnswerItem.items(of: parts, working: true)) == ["Chrome: opened amazon.in", "working: Doing screen_click"])
        #expect(shape(AnswerItem.items(of: parts, working: false)) == ["Chrome: 2 steps ›"], "stopped: it's part of the line")
    }

    @Test func approvalsAndCardsStandApart() {
        var approval = step("c1", "screen_click", app: "Chrome")
        approval.approval = .init(Confirmation(title: "Pay ₹1,499"), decision: .allowed)
        let reminder = step("r1", "reminders_add", app: "Reminders", card: Step.Card(.reminder, title: "Call the CA", detail: "Fri 10:00"))
        var failedReminder = reminder
        failedReminder.id = "r2"
        failedReminder.state = .failed
        let parts: [AnswerPart] = [.step(step("c0", "browser_open", app: "Chrome", summary: "Opened amazon.in")), .step(approval),
                                   .step(step("c2", "screen_read", app: "Chrome", summary: "Read the page")), .step(reminder), .step(failedReminder)]
        #expect(shape(AnswerItem.items(of: parts, working: false)) == [
            "Chrome: opened amazon.in", "approval: Pay ₹1,499", "Chrome: read the page", "card: Call the CA",
            "Reminders: !doing reminders_add · didn't work",
        ])
    }

    @Test func failuresAreCountedApartAndRed() {
        let group = StepGroup(steps: [
            step("w1", "whatsapp_send", app: "WhatsApp", count: messages, outcome: "sent to Rahul"),
            step("w2", "whatsapp_send", app: "WhatsApp", count: messages, state: .failed, outcome: "couldn't send to Priya"),
            step("w3", "whatsapp_read", app: "WhatsApp", summary: "Read WhatsApp with Mom",
                 count: Step.Count(one: "read %d chat", many: "read %d chats")),
        ])
        #expect(group.phrases.map(\.text) == ["sent 1 message", "1 didn't send", "read 1 chat"])
        #expect(group.phrases.map(\.failed) == [false, true, false] && group.failed)
        #expect(group.steps.map(StepGroup.line) == ["Sent to Rahul", "Couldn't send to Priya", "Read WhatsApp with Mom"])
        let allFailed = StepGroup(steps: [step("a", "screen_click", app: "Chrome", state: .failed), step("b", "screen_click", app: "Chrome", state: .failed)])
        #expect(allFailed.phrases.map(\.text) == ["2 didn't work"], "nothing worked: only the failures")
    }

    @Test func aStepWithNoAppIsTheMacsAndAToolsOwnWordsHaveNoName() {
        #expect(StepGroup(steps: [step("s", "mac_info", app: nil, summary: "Checked your Mac")]).app == "Your Mac")
        #expect(StepGroup(steps: [Step(id: "o", name: "", label: "sent to Mom", state: .done, outcome: "sent to Mom")]).app == nil)
    }

    @Test func stepsSavedWithoutACountAreCountedAsSteps() {
        let old = Step(id: "s", name: "notes_search", label: "Searching your notes", state: .done)
        #expect(StepGroup(steps: [old]).phrases.map(\.text) == ["searching your notes"])
        #expect(StepGroup(steps: [old, Step(id: "t", name: "notes_search", label: "Searching your notes", state: .done)]).phrases.map(\.text)
                == ["2 steps"])
    }

    @Test func itemsHaveTheirOwnIDs() {
        let parts: [AnswerPart] = (0..<40).flatMap { index -> [AnswerPart] in [.step(search("s\(index)", "q\(index)")), .text("t\(index)")] }
        let items = AnswerItem.items(of: parts, working: false)
        #expect(Set(items.map(\.id)).count == items.count && items.count == 80)
    }

    // A helper is one line however many steps it takes; an approval it asked for shows under it, not inside it.
    @Test func aHelperIsOneLineWithItsApprovalsUnderIt() {
        var click = step("i2", "screen_click", app: "Chrome", count: Step.Count(one: "%d click", many: "%d clicks"))
        click.approval = .init(Confirmation(title: "Pay ₹1,499"), decision: .waiting)
        let helper = Step(id: "h", name: "Agent", app: "Computer", label: "Order the phone case", state: .running,
                          inner: [step("i1", "browser_open", app: "Chrome", summary: "Opened amazon.in"), click])
        let parts: [AnswerPart] = [.text("On it."), .step(helper), .text("Ordered.")]
        #expect(shape(AnswerItem.items(of: parts, working: true)) == [
            "words: On it.", "helper Computer: 2 steps", "approval: Pay ₹1,499", "words: Ordered.",
        ])
    }

    @Test func aHelpersStepsAreAlwaysCounted() {
        let one = StepGroup(steps: [search("s1", "dosa")], counted: true)
        #expect(one.phrases.map(\.text) == ["1 search"], "a helper's single search still reads as a count")
        let reads = Step.Count(one: "read %d page", many: "read %d pages")
        let mixed = StepGroup(steps: [search("s1", "dosa"), search("s2", "timings"),
                                      step("f1", "WebFetch", app: "Web", summary: "Read zomato.com", count: reads),
                                      step("f2", "WebFetch", app: "Web", summary: "Read lbb.in", count: reads)], counted: true)
        #expect(mixed.phrases.map(\.text) == ["2 searches", "read 2 pages"])
    }
}
