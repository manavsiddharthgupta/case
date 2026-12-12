import CaseCore
import Foundation
@testable import NotchUI
import Testing

struct AnswerPartsTests {
    private let pay = Confirmation(title: "Pay ₹1,499", detail: "Chrome · Amazon checkout")

    private func step(_ id: String, _ name: String = "screen_click", state: Step.State = .running) -> Step {
        Step(id: id, name: name, label: "Clicking Pay", state: state)
    }

    @Test func wordsJoinUpAndAStepStartsANewPiece() {
        var exchange = Exchange(question: "order it")
        exchange.append("Going to ")
        exchange.append("checkout.")
        exchange.start(step("t1"))
        exchange.append("Ordered.")
        exchange.append("")
        #expect(exchange.parts == [.text("Going to checkout."), .step(step("t1")), .text("Ordered.")])
        #expect(exchange.answer == "Going to checkout.Ordered.")
    }

    @Test func whatCaseIsDoingIsTheStepRunningLast() {
        var exchange = Exchange(question: "order it")
        #expect(exchange.step == nil)
        exchange.start(step("t1"))
        #expect(exchange.step == "Clicking Pay")
        exchange.finish("t1", failed: false)
        #expect(exchange.step == nil, "done")
        exchange.start(step("t2"))
        exchange.append("Done.")
        #expect(exchange.step == nil, "words came after it")
    }

    @Test func aStepFinishesOnceAndAFailureStays() {
        var exchange = Exchange(question: "send it")
        exchange.start(step("t1", "whatsapp_send"))
        exchange.record(StepOutcome("couldn't send to Priya", failed: true), on: "t1")
        exchange.finish("t1", failed: false)
        #expect(exchange.parts.steps.first?.state == .failed && exchange.parts.steps.first?.outcome == "couldn't send to Priya")
        exchange.start(step("t2"))
        exchange.finish("t2", failed: true)
        exchange.finish("t2", failed: false)
        exchange.finish("nope", failed: true)
        #expect(exchange.parts.steps.map(\.state) == [.failed, .failed])
    }

    // Case's tools can reach the app before the stream says the step started; the step isn't made twice.
    @Test func anApprovalOrOutcomeAheadOfItsStepIsJoinedWithIt() {
        var exchange = Exchange(question: "order it")
        exchange.ask(pay, on: "t1")
        exchange.start(Step(id: "t1", name: "screen_click", app: "Chrome", label: "Clicking Place your order"))
        exchange.record(StepOutcome("sent to Mom"), on: "t2")
        exchange.start(Step(id: "t2", name: "whatsapp_send", app: "WhatsApp", label: "Sending on WhatsApp to Mom"))
        #expect(exchange.parts.steps.map(\.id) == ["t1", "t2"])
        #expect(exchange.parts.steps[0].approval?.confirmation == pay && exchange.parts.steps[0].label == "Clicking Place your order")
        #expect(exchange.parts.steps[1].outcome == "sent to Mom" && exchange.parts.steps[1].app == "WhatsApp")
    }

    // A tool says what came of its step from inside its call, so without an id it's the step running that hasn't said.
    @Test func anOutcomeWithoutAnIDGoesOnTheStepRunning() {
        var exchange = Exchange(question: "send it")
        exchange.start(Step(id: "t1", name: "whatsapp_send", app: "WhatsApp", label: "Sending on WhatsApp to Rahul"))
        exchange.record(StepOutcome("sent to Rahul"), on: nil)
        exchange.start(Step(id: "t2", name: "whatsapp_send", app: "WhatsApp", label: "Sending on WhatsApp to Priya"))
        exchange.record(StepOutcome("sent to Priya"), on: nil)
        #expect(exchange.parts.steps.map(\.outcome) == ["sent to Rahul", "sent to Priya"], "no extra line for either")
        exchange.finish("t1", failed: false)
        exchange.finish("t2", failed: false)
        exchange.record(StepOutcome("sent to Mom"), on: nil)
        #expect(exchange.parts.steps.count == 3 && exchange.parts.steps.last?.name == "", "nothing running: it gets its own line")
    }

    @Test func aStoppedAnswersUnfinishedStepsDidntFinish() {
        var exchange = Exchange(question: "order it")
        exchange.start(step("t1"))
        exchange.finish("t1", failed: false)
        exchange.start(step("t2"))
        exchange.stopSteps()
        #expect(exchange.parts.steps.map(\.state) == [.done, .failed])
    }

    @Test func anApprovalWithoutAnIDGoesOnTheStepRunningOrItsOwn() {
        var exchange = Exchange(question: "order it")
        exchange.start(step("t1"))
        #expect(exchange.ask(pay, on: nil) == "t1")
        exchange.decide("t1", allowed: true)
        let own = exchange.ask(Confirmation(title: "Delete"), on: nil)
        #expect(own != "t1" && own.hasPrefix("approval-"), "t1 already had its approval")
        #expect(exchange.parts.steps.last?.label == "Delete" && exchange.waitingApproval?.id == own)
    }

    @Test func anApprovalIsDecidedOnce() {
        var exchange = Exchange(question: "order it")
        exchange.start(step("t1"))
        exchange.ask(pay, on: "t1")
        exchange.decide("t1", allowed: false)
        exchange.decide("t1", allowed: true)
        #expect(exchange.parts.steps.first?.approval?.decision == .cancelled)
        exchange.decide("nope", allowed: true)
        #expect(exchange.waitingApproval == nil)
    }

    // Case quit while a step ran and an approval waited: opened again, neither is still going, so no old card gets buttons.
    @Test func aSavedTurnIsNeverStillGoing() {
        var turn = ChatLog.Turn(id: "t", question: "order it", asked: .now, status: .unfinished)
        turn.parts = [.step(Step(id: "t1", name: "screen_click", label: "Clicking Pay", approval: .init(pay))),
                      .step(Step(id: "t2", name: "WebSearch", label: "Searching the web"))]
        let opened = Exchange(turn)
        #expect(opened.parts.steps.map(\.state) == [.failed, .failed])
        #expect(opened.parts.steps.first?.approval?.decision == .cancelled && opened.waitingApproval == nil && opened.step == nil)
    }

    @Test func aSavedTurnComesBackTheSame() {
        var exchange = Exchange(question: "say I'm on my way", id: "turn-1", asked: Date(timeIntervalSince1970: 1_765_500_000))
        exchange.source = "notch, spoken"
        exchange.repliesTo = QuotedMessage(app: "WhatsApp", chat: "mom@s.whatsapp.net", sender: "Mom", text: "Reached?")
        exchange.start(Step(id: "t1", name: "whatsapp_send", app: "WhatsApp", label: "Sending on WhatsApp to Mom", input: ["to": "Mom"]))
        exchange.record(StepOutcome("sent to Mom"), on: "t1")
        exchange.finish("t1", failed: false)
        exchange.append("Done, told her.")
        exchange.used = [ChatLog.Used(kind: .person, title: "Mom", text: "Lives in Pune.")]
        exchange.status = .done
        exchange.ended = Date(timeIntervalSince1970: 1_765_500_009)
        let back = Exchange(ChatLog.Turn(exchange))
        #expect(back == exchange)
        var working = Exchange(question: "still going")
        working.status = .working
        #expect(ChatLog.Turn(working).status == .unfinished && Exchange(ChatLog.Turn(working)).status == .stopped, "it can't still be going")
    }
}

struct HelperStepsTests {
    private let pay = Confirmation(title: "Pay ₹1,499")

    private func helping() -> Exchange {
        var exchange = Exchange(question: "order the phone case")
        exchange.start(Step(id: "h", name: "Agent", app: "Computer", label: "Order it", inner: []))
        return exchange
    }

    @Test func aHelpersStepsGoInsideIt() {
        var exchange = helping()
        exchange.start(Step(id: "i1", name: "browser_open", label: "Opening amazon.in"), in: "h")
        exchange.start(Step(id: "i2", name: "screen_click", label: "Clicking Pay"), in: "h")
        #expect(exchange.parts.count == 1 && exchange.parts.steps.first?.inner?.map(\.id) == ["i1", "i2"])
        #expect(exchange.step == "Clicking Pay", "what Case is doing is the helper's step running")
        exchange.finish("i2", failed: false)
        exchange.finish("i1", failed: true)
        #expect(exchange.parts.steps.first?.inner?.map(\.state) == [.failed, .done])
        exchange.start(Step(id: "x", name: "screen_click", label: "Clicking"), in: "no-such-helper")
        #expect(exchange.parts.count == 2, "with no such helper, the step is the answer's own")
    }

    @Test func anApprovalOrOutcomeFindsAHelpersStep() {
        var exchange = helping()
        exchange.start(Step(id: "i1", name: "screen_click", label: "Clicking Place your order"), in: "h")
        #expect(exchange.ask(pay, on: "i1") == "i1")
        #expect(exchange.waitingApproval?.id == "i1")
        exchange.decide("i1", allowed: true)
        #expect(exchange.allSteps.first { $0.id == "i1" }?.approval?.decision == .allowed)
        exchange.start(Step(id: "i2", name: "whatsapp_send", label: "Sending"), in: "h")
        exchange.record(StepOutcome("sent to Mom"), on: nil)
        #expect(exchange.allSteps.first { $0.id == "i2" }?.outcome == "sent to Mom", "the helper's step running, not the helper")
        exchange.ask(Confirmation(title: "Delete"), on: nil)
        #expect(exchange.allSteps.first { $0.id == "i2" }?.approval?.confirmation.title == "Delete")
    }

    @Test func aStepAheadOfItsHelperIsJoinedWhenItComes() {
        var exchange = helping()
        exchange.ask(pay, on: "i1")
        exchange.start(Step(id: "i1", name: "screen_click", label: "Clicking Pay"), in: "h")
        #expect(exchange.allSteps.filter { $0.id == "i1" }.count == 1, "the approval's step isn't made twice")
    }

    @Test func stoppingStopsAHelpersStepsToo() {
        var exchange = helping()
        exchange.start(Step(id: "i1", name: "screen_click", label: "Clicking"), in: "h")
        exchange.stopSteps()
        #expect(exchange.allSteps.map(\.state) == [.failed, .failed])
    }

    @Test func aSavedHelperComesBackSettled() {
        var exchange = helping()
        exchange.start(Step(id: "i1", name: "screen_click", label: "Clicking Pay"), in: "h")
        exchange.ask(pay, on: "i1")
        let opened = Exchange(ChatLog.Turn(exchange))
        #expect(opened.waitingApproval == nil && opened.allSteps.allSatisfy { $0.state != .running })
        #expect(opened.allSteps.first { $0.id == "i1" }?.approval?.decision == .cancelled)
    }
}

@MainActor
struct ApprovalInAnswerTests {
    private let model = NotchModel()
    private let pay = Confirmation(title: "Pay ₹1,499", detail: "Chrome · Amazon checkout")

    private func answering() -> String {
        var exchange = Exchange(question: "order it")
        exchange.append("Going to checkout.")
        exchange.start(Step(id: "t1", name: "screen_click", label: "Clicking Pay"))
        model.exchanges = [exchange]
        return exchange.id
    }

    private func until(_ condition: () -> Bool) async {
        for _ in 0..<300 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    private var decisions: [Step.Approval.Decision?] { model.exchanges.first?.parts.steps.map { $0.approval?.decision } ?? [] }

    @Test func itWaitsOnItsStepThenStaysAsALine() async {
        let confirmations = Confirmations(returnDelay: .zero)
        let id = answering()
        let asking = Task { await confirmations.ask(pay, inAnswer: id, step: "t1", of: model) }
        await until { confirmations.current != nil }
        #expect(decisions == [.waiting] && model.exchanges[0].waitingApproval?.id == "t1")
        confirmations.answer(true)
        let (allowed, kept) = await asking.value
        #expect(allowed && kept && decisions == [.allowed])
    }

    @Test func everyWayOfSayingNoLeavesACancelledLine() async {
        let ways: [(String, @MainActor (Confirmations, Task<(allowed: Bool, kept: Bool), Never>) -> Void)] = [
            ("Cancel", { confirmations, _ in confirmations.answer(false) }),
            ("spoken no", { confirmations, _ in confirmations.answer(spoken: "no, don't") }),
            ("a new question", { confirmations, _ in confirmations.denyAll() }),
            ("Esc stopping the answer", { _, asking in asking.cancel() }),
        ]
        for (way, say) in ways {
            let confirmations = Confirmations(returnDelay: .zero)
            let id = answering()
            let asking = Task { await confirmations.ask(pay, inAnswer: id, step: "t1", of: model) }
            await until { confirmations.current != nil }
            say(confirmations, asking)
            let (allowed, _) = await asking.value
            #expect(!allowed && decisions == [.cancelled], "\(way)")
        }
    }

    @Test func noAnswerInTimeIsCancelled() async {
        let confirmations = Confirmations(timeout: .milliseconds(60), returnDelay: .zero)
        let (allowed, _) = await confirmations.ask(pay, inAnswer: answering(), step: "t1", of: model)
        #expect(!allowed && decisions == [.cancelled])
    }

    @Test func twoAskedAtOnceGetButtonsOneAtATimeInOrder() async {
        let confirmations = Confirmations(returnDelay: .zero)
        let id = answering()
        model.exchanges[0].start(Step(id: "t2", name: "screen_menu", label: "Choosing Delete"))
        let delete = Confirmation(title: "Delete")
        let first = Task { await confirmations.ask(pay, inAnswer: id, step: "t1", of: model) }
        await until { confirmations.current == pay }
        let second = Task { await confirmations.ask(delete, inAnswer: id, step: "t2", of: model) }
        await until { model.exchanges[0].parts.steps.allSatisfy { $0.approval != nil } }
        let prompt = ApprovalPrompt(acceptsReturn: true) { _ in }
        func prompted() -> [Bool] {
            model.exchanges[0].parts.steps.map { AnswerView.prompt(prompt, for: $0, in: model.exchanges[0]) != nil }
        }
        #expect(prompted() == [true, false], "Allow on the card shown answers what Case is asking now")
        confirmations.answer(true)
        #expect(await first.value.allowed)
        await until { confirmations.current == delete }
        #expect(prompted() == [false, true])
        confirmations.answer(false)
        #expect(await second.value.allowed == false)
        #expect(decisions == [.allowed, .cancelled])
    }

    @Test func aChatClosedWhileWaitingStillGetsItsAnswer() async {
        let confirmations = Confirmations(returnDelay: .zero)
        let id = answering()
        let asking = Task { await confirmations.ask(pay, inAnswer: id, step: "t1", of: model) }
        await until { confirmations.current != nil }
        model.exchanges = []
        confirmations.answer(true)
        let (allowed, kept) = await asking.value
        #expect(allowed && !kept, "nothing to keep it in")
    }

    @Test func withNoSuchAnswerItIsStillAsked() async {
        let confirmations = Confirmations(returnDelay: .zero)
        let asking = Task { await confirmations.ask(pay, inAnswer: "nope", step: nil, of: model) }
        await until { confirmations.current != nil }
        confirmations.answer(true)
        let (allowed, kept) = await asking.value
        #expect(allowed && !kept && model.exchanges.isEmpty)
    }
}
