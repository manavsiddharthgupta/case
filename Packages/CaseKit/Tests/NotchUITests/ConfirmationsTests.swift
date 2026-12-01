import CaseCore
@testable import NotchUI
import Testing

@MainActor
struct ConfirmationsTests {
    private let quit = Confirmation(title: "Quit Safari?", action: "Quit")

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
        async let second = confirmations.ask(Confirmation(title: "Quit Notes?", action: "Quit"))
        await Task.yield()
        #expect(confirmations.current?.title == "Quit Safari?")
        confirmations.answer(false)
        while confirmations.current?.title != "Quit Notes?" { await Task.yield() }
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
        // Up to a second: with every suite running at once, the delay's timer can run late.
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
        #expect(SpokenAnswer.parse("Yes please", action: "Quit") == true)
        #expect(SpokenAnswer.parse("quit it", action: "Quit") == true)
        #expect(SpokenAnswer.parse("yeah, no wait", action: "Quit") == false)
        #expect(SpokenAnswer.parse("don't", action: "Quit") == false)
        #expect(SpokenAnswer.parse("what's the weather", action: "Quit") == nil)

        let confirmations = Confirmations()
        async let answer = confirmations.ask(quit)
        await waitForQuestion(confirmations)
        #expect(confirmations.answer(spoken: "hmm") == false)
        #expect(confirmations.current != nil)
        #expect(confirmations.answer(spoken: "go ahead"))
        #expect(await answer)
    }
}
