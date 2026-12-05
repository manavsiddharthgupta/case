import Hands
import NotchUI
@testable import Setup
import Testing

@MainActor
struct ReadyAfterOnboardingTests {
    private let mac = FakeMac()

    @Test func readyWaitsWhileOnboardingRunsAndShowsAfter() async {
        mac.on(before: .messages)
        mac.answers[.messages] = .on
        let (flow, shown) = await mac.flow()
        await flow.pressAndSettle()
        #expect(shown() == .ready)

        flow.postponeReady()
        #expect(shown() == nil)
        await flow.tick()
        #expect(shown() == nil, "ticking doesn't bring it back")

        flow.announceReady()
        #expect(shown() == .ready)
    }

    @Test func aMacSetUpBeforeStillHearsCaseIsReadyAfterOnboarding() async {
        mac.allOn()
        let (flow, shown) = await mac.flow()
        #expect(shown() == nil)
        flow.postponeReady()
        flow.announceReady()
        #expect(shown() == .ready)
    }

    @Test func readyGoesAwayByItselfAfterOnboardingToo() async {
        mac.allOn()
        let (flow, shown) = await mac.flow()
        flow.announceReady()
        for _ in 0 ..< SetupFlow.readyTicks { await flow.tick() }
        #expect(shown() == nil)
    }

    @Test func nothingIsAnnouncedBeforeSetupIsDone() async {
        let (flow, shown) = await mac.flow()
        flow.postponeReady()
        flow.announceReady()
        guard case .checklist = shown() else {
            Issue.record("the checklist stays")
            return
        }
    }

    @Test func aQuestionKeptDuringOnboardingIsAnsweredOnceAndNothingShows() async {
        mac.allOn()
        let (flow, shown) = await mac.flow()
        flow.keep("What's the weather in Delhi?")
        #expect(shown() == nil)
        #expect(flow.takeHeldQuestion() == "What's the weather in Delhi?")
        #expect(flow.takeHeldQuestion() == nil)
    }

    @Test func setupNeverCoversOnboarding() {
        #expect(SetupFlow.mode(showing: .ready, over: .conversation, isReady: true) == .conversation)
        #expect(SetupFlow.mode(showing: nil, over: .typing, isReady: true) == .typing)
        #expect(SetupFlow.mode(showing: .ready, over: .listening, isReady: true) == .listening)
    }
}
