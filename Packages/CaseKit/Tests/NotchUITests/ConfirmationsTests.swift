import CaseCore
@testable import NotchUI
import Testing

@MainActor
struct ConfirmationsTests {
    private let quit = Confirmation(title: "Pay ₹1,499", detail: "Chrome · Checkout – Swiggy")

    private func waitForQuestion(_ confirmations: Confirmations) async {
        while confirmations.current == nil { await Task.yield() }
    }

    @Test func allowSaysYes() async {
        let confirmations = Confirmations()
        async let answer = confirmations.ask(quit)
        await waitForQuestion(confirmations)
        confirmations.answer(true)
        #expect(await answer)
        #expect(confirmations.current == nil)
    }

    @Test func oneAtATimeInOrder() async {
        let confirmations = Confirmations()
        async let first = confirmations.ask(quit)
        await waitForQuestion(confirmations)
        async let second = confirmations.ask(Confirmation(title: "Delete 3 emails", detail: "Chrome · Gmail"))
        await Task.yield()
        #expect(confirmations.current?.title == "Pay ₹1,499")
        confirmations.answer(false)
        while confirmations.current?.title != "Delete 3 emails" { await Task.yield() }
        confirmations.answer(true)
        #expect(await first == false)
        #expect(await second == true)
    }

    @Test func denyAllAnswersEverything() async {
        let confirmations = Confirmations()
        async let first = confirmations.ask(quit)
        async let second = confirmations.ask(quit)
        while confirmations.current == nil { await Task.yield() }
        await Task.yield()
        confirmations.denyAll()
        #expect(await first == false)
        #expect(await second == false)
        #expect(confirmations.current == nil)
    }

    @Test func noAnswerIsNo() async {
        let confirmations = Confirmations(timeout: .milliseconds(50), returnDelay: .milliseconds(10))
        #expect(await confirmations.ask(quit) == false)
    }

    @Test func returnWaitsAMoment() async throws {
        let confirmations = Confirmations(returnDelay: .milliseconds(30))
        async let answer = confirmations.ask(quit)
        await waitForQuestion(confirmations)
        #expect(!confirmations.acceptsReturn)
        for _ in 0 ..< 50 where !confirmations.acceptsReturn { try await Task.sleep(for: .milliseconds(20)) }
        #expect(confirmations.acceptsReturn)
        confirmations.answer(true)
        _ = await answer
    }

    @Test func callerGivingUpIsNo() async {
        let confirmations = Confirmations()
        let task = Task { await confirmations.ask(quit) }
        await waitForQuestion(confirmations)
        task.cancel()
        #expect(await task.value == false)
        while confirmations.current != nil { await Task.yield() }
    }

    @Test func spokenAnswers() async {
        #expect(SpokenAnswer.parse("Yes please") == true)
        #expect(SpokenAnswer.parse("allow it") == true, "the button's word works out loud")
        #expect(SpokenAnswer.parse("cancel") == false, "and so does the other one")
        #expect(SpokenAnswer.parse("yeah, no wait") == false)
        #expect(SpokenAnswer.parse("don't") == false)
        #expect(SpokenAnswer.parse("what's the weather") == nil)

        let confirmations = Confirmations()
        async let answer = confirmations.ask(quit)
        await waitForQuestion(confirmations)
        #expect(confirmations.answer(spoken: "hmm") == false)
        #expect(confirmations.current != nil)
        #expect(confirmations.answer(spoken: "go ahead"))
        #expect(await answer)
    }
}
