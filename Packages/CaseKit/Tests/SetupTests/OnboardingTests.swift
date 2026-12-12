import Brain
import CaseCore
import Foundation
import NotchUI
import Knowledge
@testable import Setup
import Testing

@MainActor
final class FakeClaude: Agent {
    enum Step {
        case say(String)
        case call(String, JSON = [:])
        case fail(any Error)
        case hang
    }

    var script: [[Step]] = []
    var tools: [Tool] = []
    private(set) var messages: [String] = []
    private(set) var toolResults: [String: Tool.Result] = [:]
    private var current: AsyncThrowingStream<AgentEvent, any Error>.Continuation?
    private var reply = 0

    nonisolated func send(_ text: String) -> AsyncThrowingStream<AgentEvent, any Error> {
        let (stream, continuation) = AsyncThrowingStream.makeStream(of: AgentEvent.self)
        Task { @MainActor in await self.play(text, continuation) }
        return stream
    }

    private func play(_ text: String, _ continuation: AsyncThrowingStream<AgentEvent, any Error>.Continuation) async {
        current?.finish(throwing: AgentError.cancelled)
        current = continuation
        reply += 1
        let reply = reply
        messages.append(text)
        let steps = script.isEmpty ? [.say("Next question?")] : script.removeFirst()
        for step in steps {
            guard reply == self.reply else { return }
            switch step {
            case .say(let words):
                continuation.yield(.text(words))
            case .call(let name, let input):
                continuation.yield(.tool(id: UUID().uuidString, name: "mcp__case__\(name)", input: input))
                toolResults[name] = await tools.first { $0.name == name }?.run(input)
            case .fail(let error):
                continuation.finish(throwing: error)
                current = nil
                return
            case .hang:
                return
            }
            await Task.yield()
        }
        guard reply == self.reply else { return }
        continuation.finish()
        current = nil
    }

    func interrupt() async {
        current?.finish(throwing: AgentError.cancelled)
        current = nil
    }

    func reset() async {}
}

@MainActor
final class OnboardingWorld {
    let model = NotchModel()
    let memory = SetupMemory()
    let folder = FileManager.default.temporaryDirectory.appending(path: "onboarding-\(UUID().uuidString)")
    var claudes: [FakeClaude] = []
    var scripts: [[[FakeClaude.Step]]] = []
    var connectError: (any Error)?
    var status = ClaudeCLI.Status.ready
    var kept: [String] = []
    var ended = 0
    var asked: [Bool] = []

    var about: AboutYou { AboutYou(url: folder.appending(path: "about-you.md")) }
    var claude: FakeClaude { claudes.last! }

    func flow() -> Onboarding {
        let mac = Onboarding.Mac(accountName: "Priya Sharma", apps: ["Slack", "WhatsApp"]) { [unowned self] in status }
        let flow = Onboarding(model: model, memory: memory, about: about, mac: mac, keep: { [unowned self] in kept.append($0) }) { [unowned self] tools in
            if let connectError { throw connectError }
            let claude = FakeClaude()
            claude.tools = tools
            if !scripts.isEmpty { claude.script = scripts.removeFirst() }
            claudes.append(claude)
            return Onboarding.Session(agent: claude) { [unowned self] in ended += 1 }
        }
        flow.goodbyeTime = .zero
        flow.onAsked = { [unowned self] in asked.append($0) }
        return flow
    }

    func until(_ condition: () -> Bool, _ what: String = "", sourceLocation: SourceLocation = #_sourceLocation) async {
        for _ in 0 ..< 200 where !condition() { try? await Task.sleep(for: .milliseconds(10)) }
        #expect(condition(), "\(what)", sourceLocation: sourceLocation)
    }

    var latest: Exchange? { model.exchanges.last }
    var isWaitingForAnswer: Bool { latest?.status == .done }

    deinit { try? FileManager.default.removeItem(at: folder) }
}

@MainActor
struct OnboardingTests {
    private let world = OnboardingWorld()

    private func save(_ about: String) -> FakeClaude.Step { .call("onboarding_save_about_you", ["about": .string(about)]) }
    private static let finish = FakeClaude.Step.call("onboarding_finish", ["covered": ["name", "work", "people", "apps"]])

    private func started(_ flow: Onboarding) async -> Task<Void, Never> {
        let running = Task { await flow.run() }
        await world.until({ world.isWaitingForAnswer }, "the first question")
        return running
    }

    private func answered(_ flow: Onboarding, _ text: String) async {
        let replies = world.claude.messages.count
        flow.answer(text)
        await world.until({ world.claude.messages.count > replies && (world.isWaitingForAnswer || !flow.isRunning) }, "a reply to \(text)")
    }

    // MARK: Starting

    @Test func theFirstQuestionComesWithNothingAskedAboveIt() async {
        world.scripts = [[[.say("Hi! This takes about two minutes. Should I call you Priya?")]]]
        let flow = world.flow()
        _ = await started(flow)
        #expect(flow.isRunning)
        #expect(world.model.isOnboarding)
        #expect(world.latest?.question == "")
        #expect(world.latest?.answer == "Hi! This takes about two minutes. Should I call you Priya?")
        #expect(world.asked == [true])
    }

    @Test func claudeIsToldTheAccountNameAndAppsToCheckInsteadOfAsking() async {
        let flow = world.flow()
        _ = await started(flow)
        let opening = world.claude.messages[0]
        #expect(opening.contains("Onboarding starts now. Greet them"))
        #expect(opening.contains("Name on this Mac's account: Priya Sharma"))
        #expect(opening.contains("Apps on this Mac: Slack, WhatsApp"))
        #expect(!opening.contains("Already saved"))
    }

    @Test func eachAnswerGoesToClaudeAsTheUserSaidItAndShowsAboveTheNextQuestion() async {
        let flow = world.flow()
        _ = await started(flow)
        await answered(flow, "haan, Priya is fine. Main 3S mein kaam karti hoon")
        #expect(world.claude.messages.last == "haan, Priya is fine. Main 3S mein kaam karti hoon")
        #expect(world.latest?.question == "haan, Priya is fine. Main 3S mein kaam karti hoon")
        #expect(world.asked == [true, false])
        #expect(flow.answers == 1)
    }

    @Test func aFinishedOnboardingNeverRunsAgain() async {
        world.scripts = [[[.say("All set."), Self.finish]]]
        let flow = world.flow()
        await flow.run()
        #expect(flow.isDone)
        await world.flow().run()
        #expect(world.claudes.count == 1, "no second Claude")
    }

    // MARK: What Claude keeps

    @Test func whatClaudeSavesReplacesWhatItSavedBefore() async {
        world.scripts = [[[.say("Name?")], [save("- Name: Priya Sharma, goes by Priya"), .say("Work?")],
                          [save("- Name: Priya Sharma, goes by Priya\n- Works at 3S on the PMS assistant"), .say("People?")]]]
        let flow = world.flow()
        _ = await started(flow)
        await answered(flow, "Priya")
        #expect(world.about.text == "- Name: Priya Sharma, goes by Priya")
        await answered(flow, "3S, PMS assistant")
        #expect(world.about.text == "- Name: Priya Sharma, goes by Priya\n- Works at 3S on the PMS assistant")
    }

    @Test func aPasswordInWhatClaudeSavesIsHidden() async {
        world.scripts = [[[.say("Name?")], [save("- Name: Priya\n- Wifi password: hunter2secret"), .say("Work?")]]]
        let flow = world.flow()
        _ = await started(flow)
        await answered(flow, "Priya, and my wifi password is hunter2secret")
        let saved = world.about.text ?? ""
        #expect(saved.contains("Priya"))
        #expect(!saved.contains("hunter2secret"))
    }

    @Test func whatClaudeSavesIsCappedSoItFitsInEveryConversation() async {
        world.scripts = [[[.say("Name?")], [save(String(repeating: "- A friend called Rohan\n", count: 300)), .say("Work?")]]]
        let flow = world.flow()
        _ = await started(flow)
        await answered(flow, "lots of friends")
        #expect((world.about.text?.count ?? 0) <= AboutYou.longest)
    }

    @Test func savingNothingIsRefused() async {
        world.scripts = [[[.say("Name?")], [save("   "), .say("Work?")]]]
        let flow = world.flow()
        _ = await started(flow)
        await answered(flow, "skip")
        #expect(world.claude.toolResults["onboarding_save_about_you"]?.isError == true)
        #expect(world.about.text == nil)
    }

    @Test func aQuestionAskedInsteadOfAnAnswerIsKeptForAfter() async {
        world.scripts = [[[.say("Name?")],
                          [.call("onboarding_keep_for_later", ["request": "What's the weather in Delhi?"]), .say("I'll check right after this. Name?")]]]
        let flow = world.flow()
        _ = await started(flow)
        await answered(flow, "What's the weather in Delhi?")
        #expect(world.kept == ["What's the weather in Delhi?"])
        #expect(flow.isRunning)
    }

    @Test func keepingNothingIsRefused() async {
        world.scripts = [[[.say("Name?")], [.call("onboarding_keep_for_later", ["request": "None. (Not a request, ignore.)"]), .say("Work?")]]]
        let flow = world.flow()
        _ = await started(flow)
        await answered(flow, "Priya")
        #expect(world.kept.isEmpty)
        #expect(world.claude.toolResults["onboarding_keep_for_later"]?.isError == true)
    }

    @Test func onlyRealRequestsCountAsRequests() {
        for nothing in ["none", "None.", "N/A", "nothing", "(none)", "No request", "none - ignore", "   "] {
            #expect(!Onboarding.isRequest(nothing), "\(nothing)")
        }
        for request in ["What's the weather in Delhi?", "Open Spotify", "remind me at 6", "No, wait, call Devansh"] {
            #expect(Onboarding.isRequest(request), "\(request)")
        }
    }

    // MARK: Finishing

    @Test func finishingWaitsForTheClosingLineThenClearsTheNotchAndStopsClaude() async {
        world.scripts = [[[.say("Name?")], [save("- Name: Priya"), .say("You're all set, Priya."), Self.finish]]]
        let flow = world.flow()
        let running = await started(flow)
        flow.answer("Priya")
        await running.value
        #expect(flow.isDone)
        #expect(!flow.isRunning)
        #expect(!world.model.isOnboarding)
        #expect(world.model.exchanges.isEmpty)
        #expect(world.ended == 1)
        #expect(world.asked == [true], "no typing box after the closing line")
    }

    @Test func finishingBeforeAllFourAreCoveredIsRefused() async {
        world.scripts = [[[.say("Name?")], [.call("onboarding_finish", ["covered": ["name", "work"]]), .say("Who do you talk to most?")]]]
        let flow = world.flow()
        _ = await started(flow)
        await answered(flow, "Priya, developer at 3S")
        #expect(flow.isRunning)
        #expect(!flow.isFinishing)
        let refusal = world.claude.toolResults["onboarding_finish"]
        #expect(refusal?.isError == true)
        #expect(refusal?.text.contains("the people they deal with most and their apps and languages") == true)
        #expect(world.asked == [true, false], "the next question waits for an answer")
    }

    @Test func finishingWithNothingCoveredIsRefused() async {
        world.scripts = [[[.call("onboarding_finish"), .say("Hi! Should I call you Priya?")]]]
        let flow = world.flow()
        _ = await started(flow)
        #expect(flow.isRunning)
        #expect(world.claude.toolResults["onboarding_finish"]?.isError == true)
    }

    @Test func afterTheLastAnswerItMayFinishWithTopicsLeft() async {
        let flow = world.flow()
        _ = await started(flow)
        for index in 1 ..< Onboarding.mostAnswers { await answered(flow, "answer \(index)") }
        world.claude.script = [[.call("onboarding_finish", ["covered": ["name"]]), .say("All set.")]]
        flow.answer("the last one")
        await world.until({ !flow.isRunning }, "finished")
        #expect(world.claude.toolResults["onboarding_finish"]?.isError == false)
    }

    @Test func answersAfterFinishingAreIgnored() async {
        world.scripts = [[[.say("Name?")], [Self.finish, .say("All set."), .hang]]]
        let flow = world.flow()
        _ = await started(flow)
        flow.answer("Priya")
        await world.until({ flow.isFinishing }, "onboarding_finish")
        flow.answer("one more thing")
        #expect(flow.answers == 1)
        #expect(world.claude.messages.count == 2)
    }

    @Test func theLastAllowedAnswerTellsClaudeToFinish() async {
        let flow = world.flow()
        _ = await started(flow)
        for index in 1 ..< Onboarding.mostAnswers { await answered(flow, "answer \(index)") }
        #expect(!world.claude.messages.last!.contains("last answer"))
        world.claude.script = [[.say("All set."), Self.finish]]
        flow.answer("the last one")
        await world.until({ !flow.isRunning }, "finished")
        #expect(world.claude.messages.last!.hasPrefix("the last one\n\n[That was their last answer."))
    }

    @Test func pastTheLastAnswerItEndsEvenIfClaudeDoesnt() async {
        let flow = world.flow()
        let running = await started(flow)
        for index in 1 ... Onboarding.mostAnswers { flow.answer("answer \(index)"); await world.until({ world.isWaitingForAnswer || !flow.isRunning }) }
        await running.value
        #expect(flow.isDone)
        #expect(!flow.isFinishing, "Claude never called onboarding_finish")
    }

    @Test func aBriefSilentFinishEndsWithoutWaiting() async {
        world.scripts = [[[Self.finish]]]
        let flow = world.flow()
        await flow.run()
        #expect(flow.isDone)
        #expect(world.asked.isEmpty)
    }

    // MARK: Answering over a reply

    @Test func anAnswerWhileClaudeIsStillWritingReplacesThatReply() async {
        world.scripts = [[[.say("Name?")], [.say("So you work at"), .hang], [.say("Got it. People?")]]]
        let flow = world.flow()
        _ = await started(flow)
        flow.answer("3S")
        await world.until({ world.latest?.answer == "So you work at" }, "the reply starting")
        await answered(flow, "actually, SkyClad")
        #expect(world.latest?.question == "actually, SkyClad")
        #expect(world.latest?.answer == "Got it. People?")
        #expect(world.latest?.status == .done)
        #expect(world.model.exchanges.count == 1)
    }

    // MARK: When Claude can't be reached

    @Test func claudeFailingShowsWhatToDoAndWaitsForTryAgain() async {
        world.scripts = [[[.say("Name?")], [.fail(AgentError.stopped(nil))]]]
        let flow = world.flow()
        _ = await started(flow)
        flow.answer("Priya")
        await world.until({ if case .failed = world.latest?.status { true } else { false } }, "failed")
        #expect(world.latest?.status == .failed("Couldn't reach Claude. Check your internet, then try again."))
        #expect(flow.isRunning, "onboarding stays until it's done")
        #expect(world.asked == [true])
    }

    @Test func claudesOwnErrorIsShownInOneLine() async {
        world.scripts = [[[.say("Name?")], [.fail(AgentError.failed("You've hit your limit · resets 5pm\nmore details"))]]]
        let flow = world.flow()
        _ = await started(flow)
        flow.answer("Priya")
        await world.until({ if case .failed = world.latest?.status { true } else { false } })
        #expect(world.latest?.status == .failed("Claude couldn't answer: You've hit your limit · resets 5pm"))
    }

    @Test func aSignedOutOrMissingClaudeCodeSaysHowToFixIt() async {
        world.scripts = [[[.say("Name?")], [.fail(AgentError.stopped("not logged in"))]], [[.fail(AgentError.notInstalled)]]]
        let flow = world.flow()
        _ = await started(flow)
        world.status = .signedOut
        flow.answer("Priya")
        await world.until({ if case .failed = world.latest?.status { true } else { false } })
        #expect(world.latest?.status == .failed("Claude Code is signed out. Run claude auth login in Terminal, then try again."))

        world.status = .notInstalled
        flow.retry()
        await world.until({ world.claudes.count == 2 && world.latest?.status == .failed("Claude Code isn't installed. Install it, then try again.") })
    }

    @Test func tryAgainStartsAFreshClaudeThatCarriesOnWithWhatWasSavedAndTheMissedAnswer() async {
        world.scripts = [
            [[.say("Name?")], [save("- Name: Priya"), .say("Work?")], [.fail(AgentError.stopped(nil))]],
            [[.say("Thanks! And who do you talk to most?")]],
        ]
        let flow = world.flow()
        _ = await started(flow)
        await answered(flow, "Priya")
        flow.answer("I work at 3S")
        await world.until({ if case .failed = world.latest?.status { true } else { false } })

        flow.retry()
        await world.until({ world.claudes.count == 2 && world.isWaitingForAnswer }, "the fresh Claude's question")
        #expect(world.ended == 1, "the broken Claude is stopped")
        let opening = world.claude.messages[0]
        #expect(opening.contains("Don't greet them again"))
        #expect(opening.contains("Already saved; ask only about what's missing:\n- Name: Priya"))
        #expect(opening.contains("Their last answer, which you hadn't replied to yet: I work at 3S"))
        #expect(world.latest?.question == "I work at 3S")
        #expect(world.latest?.answer == "Thanks! And who do you talk to most?")
        #expect(world.asked == [true, false, false])
        #expect(flow.answers == 2, "trying again isn't another answer")
    }

    @Test func tryAgainOnlyWorksAfterAFailure() async {
        let flow = world.flow()
        _ = await started(flow)
        flow.retry()
        try? await Task.sleep(for: .milliseconds(50))
        #expect(world.claudes.count == 1)
        #expect(world.ended == 0)
    }

    @Test func claudeNotStartingAtAllIsAFailureTooAndTryAgainStartsIt() async {
        world.connectError = AgentError.notInstalled
        world.status = .notInstalled
        let flow = world.flow()
        let running = Task { await flow.run() }
        await world.until({ if case .failed = world.latest?.status { true } else { false } }, "failed to start")
        #expect(world.latest?.status == .failed("Claude Code isn't installed. Install it, then try again."))

        world.connectError = nil
        world.status = .ready
        world.scripts = [[[.say("Hi! Should I call you Priya?")]]]
        flow.retry()
        await world.until({ world.isWaitingForAnswer }, "the first question after all")
        #expect(world.claude.messages[0].contains("Onboarding starts now. Greet them"), "nothing was asked yet")
        #expect(world.asked == [true], "still the first question, so the typing box opens")
        running.cancel()
    }

    // MARK: Quitting halfway

    @Test func aCaseQuitHalfwayStartsAgainFromWhatWasSaved() async {
        world.scripts = [[[.say("Name?")], [save("- Name: Priya"), .say("Work?")]]]
        let first = world.flow()
        _ = await started(first)
        await answered(first, "Priya")
        #expect(!first.isDone)

        world.model.exchanges = []
        world.asked = []
        let again = world.flow()
        _ = await started(again)
        let opening = world.claude.messages[0]
        #expect(opening.contains("Case was closed before it finished. Greet them briefly and carry on."))
        #expect(opening.contains("- Name: Priya"))
        #expect(!opening.contains("hadn't replied"))
    }

    @Test func aCaseQuitDuringTheClosingLineCountsAsDone() async {
        world.scripts = [[[.say("Name?")], [.say("All set."), Self.finish]]]
        let flow = world.flow()
        flow.goodbyeTime = .seconds(30)
        _ = await started(flow)
        flow.answer("Priya")
        await world.until({ flow.isDone }, "done before the closing line goes")
        #expect(flow.isRunning)
    }

    @Test func answersBeforeItStartsGoNowhere() async {
        let flow = world.flow()
        flow.answer("hello")
        flow.retry()
        #expect(world.claudes.isEmpty)
        #expect(flow.answers == 0)
    }

    // MARK: Tools

    @Test func onboardingsClaudeGetsOnlyItsFourTools() {
        #expect(world.flow().tools.map(\.name) == ["onboarding_save_about_you", "onboarding_save_projects", "onboarding_keep_for_later", "onboarding_finish"])
    }

    @Test func projectsGoToTheProjectListNotAboutYou() async {
        world.scripts = [[[.say("Name?")],
                          [save("- Name: Priya\n- Projects: CartBook, Payments\n- Work: engineer"),
                           .call("onboarding_save_projects", ["names": ["CartBook", " Payments revamp ", "  "]]), .say("People?")]]]
        let flow = world.flow()
        var projects: [[String]] = []
        flow.onProjects = { projects.append($0) }
        _ = await started(flow)
        await answered(flow, "I'm Priya, an engineer on CartBook and the payments revamp")
        #expect(world.about.lines == ["Name: Priya", "Work: engineer"], "a Projects line written anyway is left out")
        #expect(projects == [["CartBook", "Payments revamp"]])
        #expect(world.claude.toolResults["onboarding_save_projects"]?.isError == false)
    }

    @Test func savingNoProjectsIsRefused() async {
        world.scripts = [[[.say("Name?")], [.call("onboarding_save_projects", ["names": []]), .say("Work?")]]]
        let flow = world.flow()
        var projects: [[String]] = []
        flow.onProjects = { projects.append($0) }
        _ = await started(flow)
        await answered(flow, "none")
        #expect(world.claude.toolResults["onboarding_save_projects"]?.isError == true)
        #expect(projects.isEmpty)
    }

    @Test func theInstructionsSendProjectsToTheirOwnTool() {
        #expect(Onboarding.instructions.contains("call onboarding_save_projects"))
    }
}

@MainActor
struct AboutYouTests {
    private let url = FileManager.default.temporaryDirectory.appending(path: "about-\(UUID().uuidString).md")

    @Test func nothingSavedIsNil() {
        #expect(AboutYou(url: url).text == nil)
        #expect(AboutYou(url: nil).text == nil)
    }

    @Test func savedTextReadsBackTrimmed() {
        AboutYou(url: url).save("\n- Name: Priya\n\n")
        #expect(AboutYou(url: url).text == "- Name: Priya")
        try? FileManager.default.removeItem(at: url)
    }
}
