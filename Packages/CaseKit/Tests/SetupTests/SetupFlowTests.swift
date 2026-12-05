import Brain
import Foundation
import Hands
import NotchUI
@testable import Setup
import Testing

@MainActor
struct SetupFlowTests {
    private let mac = FakeMac()

    private func rows(_ setup: Setup?) -> [SetupRow] {
        if case .checklist(let rows) = setup { rows } else { [] }
    }

    private func row(_ id: String, _ setup: Setup?) throws -> SetupRow {
        try #require(rows(setup).first { $0.id == id })
    }

    private func current(_ setup: Setup?) -> SetupRow? {
        rows(setup).first { !$0.isDone }
    }

    // MARK: The checklist

    @Test func aFreshMacGoesThroughClaudeCodeAndEveryPermissionInOrder() async throws {
        let (flow, shown) = await mac.flow()
        #expect(rows(shown()).map(\.id) == ["claude", "accessibility", "screenRecording", "fullDiskAccess", "microphone",
                                            "contacts", "reminders", "chrome", "messages"])
        #expect(try row("claude", shown()).state == .done("Ready"))
        #expect(current(shown())?.id == "accessibility")
        #expect(current(shown())?.state == .current(action: "Allow"))
        #expect(rows(shown()).dropFirst(2).allSatisfy { $0.state == .later })
        #expect(!flow.isReady)
    }

    @Test func aMacWithoutChromeHasNoChromeRow() async {
        mac.hasChrome = false
        let (_, shown) = await mac.flow()
        #expect(rows(shown()).count == 8)
        #expect(!rows(shown()).contains { $0.id == "chrome" })
    }

    @Test func everythingOnAtLaunchShowsNothingAndCaseIsReady() async {
        mac.allOn()
        let (flow, shown) = await mac.flow()
        #expect(flow.isReady)
        #expect(shown() == nil)
        #expect(mac.asked.isEmpty)
    }

    @Test func chromeMissingDoesntHoldCaseBack() async {
        mac.allOn()
        mac.states[.chrome] = .off
        mac.hasChrome = false
        let (flow, _) = await mac.flow()
        #expect(flow.isReady)
    }

    // MARK: Claude Code

    @Test func claudeCodeNotInstalledComesFirstAndInstallOpensItsPage() async throws {
        mac.claude = .notInstalled
        let (flow, shown) = await mac.flow()
        #expect(try row("claude", shown()).state == .current(action: "Install"))
        #expect(try row("accessibility", shown()).state == .later)
        flow.press(.primary)
        #expect(mac.opened == ["install"])
        #expect(mac.asked.isEmpty)
    }

    @Test func signedOutOpensTerminal() async throws {
        mac.claude = .signedOut
        let (flow, shown) = await mac.flow()
        #expect(try row("claude", shown()).title == "Sign in to Claude Code")
        #expect(try row("claude", shown()).state == .current(action: "Open Terminal"))
        flow.press(.primary)
        #expect(mac.opened == ["terminal"])
    }

    @Test func recheckBringsTheChecklistBack() async throws {
        mac.allOn()
        let (flow, shown) = await mac.flow()
        #expect(flow.isReady)
        mac.claude = .signedOut
        flow.recheck()
        await flow.tick()
        #expect(!flow.isReady)
        #expect(try row("claude", shown()).title == "Sign in to Claude Code")
    }

    // MARK: Switched on in System Settings

    @Test func accessibilityWaitsForTheSwitchThenMovesOn() async throws {
        let (flow, shown) = await mac.flow()
        await flow.pressAndSettle()
        #expect(mac.asked == [.accessibility])
        let waiting = try row("accessibility", shown())
        #expect(waiting.title == "Switch on Case in Accessibility")
        #expect(waiting.why == "Privacy & Security › Accessibility")
        #expect(waiting.state == .waiting(action: "Open Settings", sends: .primary, isWatched: true))
        await flow.pressAndSettle()
        #expect(mac.asked == [.accessibility, .accessibility])
        mac.states[.accessibility] = .on
        await flow.tick()
        #expect(try row("accessibility", shown()).state == .done("On"))
        #expect(current(shown())?.id == "screenRecording")
    }

    @Test func screenRecordingWaitsWithReopenSinceTheMacOnlySaysOnceCaseRestarts() async throws {
        mac.on(before: .screenRecording)
        mac.screenAtLaunch = false
        let (flow, shown) = await mac.flow()
        await flow.pressAndSettle()
        let waiting = try row("screenRecording", shown())
        #expect(waiting.title == "Switch on Case in Screen Recording")
        #expect(waiting.state == .waiting(action: "Reopen", sends: .reopen, isWatched: false))
        flow.press(.reopen)
        #expect(mac.opened == ["reopen"])
    }

    @Test func screenRecordingOnAfterLaunchAsksToReopen() async throws {
        mac.on(before: .fullDiskAccess)
        mac.screenAtLaunch = false
        let (flow, shown) = await mac.flow()
        let reopen = try row("screenRecording", shown())
        #expect(reopen.why == "It's on. Reopen Case to start using it")
        #expect(reopen.state == .current(action: "Reopen"))
        #expect(!flow.isReady)
        flow.press(.primary)
        #expect(mac.opened == ["reopen"])
        #expect(mac.asked.isEmpty)
    }

    @Test func screenRecordingOnAtLaunchIsDone() async throws {
        mac.on(before: .fullDiskAccess)
        let (_, shown) = await mac.flow()
        #expect(try row("screenRecording", shown()).state == .done("On"))
        #expect(current(shown())?.id == "fullDiskAccess")
        #expect(current(shown())?.state == .current(action: "Open Settings"))
    }

    @Test func fullDiskAccessIsNoticedWithoutAReopen() async throws {
        mac.on(before: .fullDiskAccess)
        let (flow, shown) = await mac.flow()
        await flow.pressAndSettle()
        #expect(try row("fullDiskAccess", shown()).state == .waiting(action: "Open Settings", sends: .primary, isWatched: true))
        mac.states[.fullDiskAccess] = .on
        await flow.tick()
        #expect(current(shown())?.id == "microphone")
    }

    // MARK: Pop-ups

    @Test func allowedInThePopUpMovesOn() async throws {
        mac.on(before: .microphone)
        mac.answers[.microphone] = .on
        let (flow, shown) = await mac.flow()
        await flow.pressAndSettle()
        #expect(mac.asked == [.microphone])
        #expect(try row("microphone", shown()).state == .done("On"))
        #expect(current(shown())?.id == "contacts")
    }

    @Test func turnedDownInThePopUpStaysWithOpenSettings() async throws {
        mac.on(before: .microphone)
        mac.answers[.microphone] = .refused
        let (flow, shown) = await mac.flow()
        await flow.pressAndSettle()
        let row = try row("microphone", shown())
        #expect(row.why == "Said no before. Switch on Case there")
        #expect(row.state == .current(action: "Open Settings"))
        #expect(!flow.isReady)
        await flow.pressAndSettle()
        #expect(try self.row("microphone", shown()).state == .waiting(action: "Open Settings", sends: .primary, isWatched: true))
        mac.states[.microphone] = .on
        await flow.tick()
        #expect(current(shown())?.id == "contacts")
    }

    @Test func turnedDownBeforeLaunchStartsWithOpenSettings() async throws {
        mac.on(before: .microphone)
        mac.states[.microphone] = .refused
        let (_, shown) = await mac.flow()
        #expect(try row("microphone", shown()).state == .current(action: "Open Settings"))
    }

    @Test func pressesWaitWhileAPopUpIsUp() async throws {
        mac.on(before: .microphone)
        let (flow, _) = await mac.flow()
        flow.press(.primary)
        #expect(flow.isAsking)
        await flow.pressAndSettle()
        #expect(mac.asked == [.microphone])
    }

    // MARK: Chrome and Messages

    @Test func chromeAllowedMovesOnToMessages() async throws {
        mac.on(before: .chrome)
        mac.answers[.chrome] = .on
        let (flow, shown) = await mac.flow()
        #expect(current(shown())?.state == .current(action: "Allow"))
        await flow.pressAndSettle()
        #expect(try row("chrome", shown()).state == .done("On"))
        #expect(current(shown())?.id == "messages")
    }

    @Test func messagesAllowedMakesCaseReady() async throws {
        mac.on(before: .messages)
        mac.answers[.messages] = .on
        let (flow, shown) = await mac.flow()
        #expect(current(shown())?.id == "messages")
        await flow.pressAndSettle()
        #expect(flow.isReady)
        #expect(shown() == .ready)
    }

    @Test func chromeTurnedDownInThePopUpPointsToSettings() async throws {
        mac.on(before: .chrome)
        mac.answers[.chrome] = .refused
        mac.closed = [.chrome]
        let (flow, shown) = await mac.flow()
        await flow.pressAndSettle()
        #expect(try row("chrome", shown()).why == "Said no before. Switch on Case there")
        #expect(try row("chrome", shown()).state == .current(action: "Open Settings"))
    }

    @Test func aChromeHiccupIsntANo() async throws {
        mac.on(before: .chrome)
        mac.answers[.chrome] = .off
        mac.closed = [.chrome]
        let (flow, shown) = await mac.flow()
        await flow.pressAndSettle()
        let row = try row("chrome", shown())
        #expect(row.why == "So Case can find, switch and close your tabs")
        #expect(row.state == .current(action: "Allow"))
    }

    @Test func chromeTurnedDownBeforeWaitsForCheckAgain() async throws {
        mac.on(before: .chrome)
        mac.states[.chrome] = .refused
        mac.closed = [.chrome]
        let (flow, shown) = await mac.flow()
        #expect(current(shown())?.state == .current(action: "Allow"))
        await flow.pressAndSettle()
        let waiting = try row("chrome", shown())
        #expect(waiting.title == "Switch on Chrome under Case")
        #expect(waiting.why == "Privacy & Security › Automation")
        #expect(waiting.state == .waiting(action: "Check again", sends: .primary, isWatched: false))
        await flow.tick()
        #expect(try row("chrome", shown()).state == .waiting(action: "Check again", sends: .primary, isWatched: false))
        mac.states[.chrome] = .on
        await flow.pressAndSettle()
        #expect(try row("chrome", shown()).state == .done("On"))
    }

    @Test func chromeAndMessagesAllowedBeforeStayOnWhileClosed() async {
        mac.on(before: .chrome)
        mac.answers[.chrome] = .on
        mac.answers[.messages] = .on
        let (first, _) = await mac.flow()
        await first.pressAndSettle()
        await first.pressAndSettle()
        #expect(first.isReady)

        mac.closed = [.chrome, .messages]
        let (relaunched, shown) = await mac.flow()
        #expect(relaunched.isReady)
        #expect(shown() == nil)
        #expect(mac.asked == [.chrome, .messages])
    }

    @Test func chromeNeverAllowedAndClosedStillAsks() async {
        mac.on(before: .chrome)
        mac.closed = [.chrome, .messages]
        let (flow, shown) = await mac.flow()
        #expect(!flow.isReady)
        #expect(current(shown())?.id == "chrome")
        #expect(current(shown())?.state == .current(action: "Allow"))
    }

    @Test func chromeTurnedOffSinceIsForgotten() async {
        mac.allOn()
        let (first, _) = await mac.flow()
        #expect(first.isReady)

        mac.states[.chrome] = .refused
        let (open, openShown) = await mac.flow()
        #expect(current(openShown())?.state == .current(action: "Open Settings"))
        #expect(!open.isReady)

        mac.closed = [.chrome]
        let (closed, closedShown) = await mac.flow()
        #expect(current(closedShown())?.id == "chrome")
        #expect(!closed.isReady)
    }

    @Test func chromeResetWhileOpenIsntOn() async {
        mac.allOn()
        let (first, _) = await mac.flow()
        #expect(first.isReady)

        mac.states[.chrome] = .off
        let (reset, shown) = await mac.flow()
        #expect(!reset.isReady)
        #expect(current(shown())?.id == "chrome")
        #expect(current(shown())?.state == .current(action: "Allow"))
    }

    // MARK: Switched off later

    @Test func stillReadyWhenNothingChanged() async {
        mac.allOn()
        let (flow, shown) = await mac.flow()
        #expect(await flow.isStillReady())
        #expect(shown() == nil)
    }

    @Test func aPermissionSwitchedOffLaterBringsTheChecklistBack() async throws {
        mac.allOn()
        let (flow, shown) = await mac.flow()
        mac.states[.accessibility] = .off
        #expect(await flow.isStillReady() == false)
        #expect(!flow.isReady)
        await flow.tick()
        #expect(current(shown())?.id == "accessibility")
        mac.states[.accessibility] = .on
        await flow.tick()
        #expect(flow.isReady)
        #expect(shown() == .ready)
    }

    @Test func aClosedChromeIsStillReady() async {
        mac.allOn()
        let (flow, _) = await mac.flow()
        mac.closed = [.chrome, .messages]
        #expect(await flow.isStillReady())
    }

    // MARK: Ready

    @Test func readyShowsOnceTheLastIsOnThenGoesAway() async {
        mac.on(before: .messages)
        mac.answers[.messages] = .on
        let (flow, shown) = await mac.flow()
        #expect(!flow.isReady)
        await flow.pressAndSettle()
        #expect(flow.isReady)
        #expect(shown() == .ready)
        for _ in 0 ..< SetupFlow.readyTicks { await flow.tick() }
        #expect(shown() == nil)
    }

    @Test func readyIsShownOnlyOnce() async {
        mac.on(before: .messages)
        let flow = SetupFlow(system: mac.system)
        var shown: [Setup?] = []
        flow.show = { shown.append($0) }
        await flow.tick()
        mac.states[.messages] = .on
        await flow.tick()
        for _ in 0 ..< SetupFlow.readyTicks { await flow.tick() }
        #expect(shown.filter { $0 == .ready }.count == 1)
        #expect(shown.last == .some(nil))
    }

    @Test func gotItClosesReady() async {
        mac.on(before: .chrome)
        let (flow, shown) = await mac.flow()
        mac.states[.chrome] = .on
        mac.states[.messages] = .on
        await flow.tick()
        #expect(shown() == .ready)
        flow.press(.primary)
        #expect(shown() == nil)
    }

    // MARK: A question asked too early

    @Test func aHeldQuestionSaysWhatItsWaitingFor() async {
        mac.on(before: .screenRecording)
        mac.screenAtLaunch = false
        let (flow, _) = await mac.flow()
        #expect(flow.hold("What's on my screen?")
            == .held(question: "What's on my screen?", detail: "Case needs Screen Recording to see your windows. It'll answer this once it's on."))
        mac.states[.screenRecording] = .on
        await flow.tick()
        #expect(flow.hold("What's on my screen?")
            == .held(question: "What's on my screen?", detail: "Reopen Case so it can see your windows. It'll answer this then."))
    }

    @Test func aHeldQuestionNamesTheNextPermission() async {
        mac.on(before: .microphone)
        let (flow, _) = await mac.flow()
        #expect(flow.hold("Remind me at 6")
            == .held(question: "Remind me at 6", detail: "Case needs Microphone first. It'll answer this once setup is done."))
    }

    @Test func aHeldQuestionWithoutClaudeCode() async {
        mac.claude = .notInstalled
        let (flow, _) = await mac.flow()
        #expect(flow.hold("Hi") == .held(question: "Hi", detail: "Case needs Claude Code to answer. It'll answer this once it's set up."))
    }

    @Test func aHeldQuestionSurvivesAReopenAndIsTakenOnce() async {
        let (first, _) = await mac.flow()
        _ = first.hold("What time is it?")
        let (reopened, _) = await mac.flow()
        #expect(reopened.takeHeldQuestion() == "What time is it?")
        #expect(reopened.takeHeldQuestion() == nil)
    }
}

@MainActor
struct SetupPlacementTests {
    private let checklist = Setup.checklist([])
    private let held = Setup.held(question: "Hi", detail: "")

    @Test func aRestingNotchShowsSetup() {
        #expect(SetupFlow.mode(showing: checklist, over: .resting, isReady: false) == .setup(checklist))
    }

    @Test func anAnswerBeingReadIsNeverCovered() {
        #expect(SetupFlow.mode(showing: checklist, over: .conversation, isReady: false) == .conversation)
        #expect(SetupFlow.mode(showing: .ready, over: .conversation, isReady: true) == .conversation)
    }

    @Test func typingAndTalkingAreNeverCovered() {
        #expect(SetupFlow.mode(showing: checklist, over: .typing, isReady: false) == .typing)
        #expect(SetupFlow.mode(showing: checklist, over: .listening, isReady: false) == .listening)
    }

    @Test func aHeldQuestionStaysUntilReady() {
        #expect(SetupFlow.mode(showing: checklist, over: .setup(held), isReady: false) == .setup(held))
        #expect(SetupFlow.mode(showing: .ready, over: .setup(held), isReady: true) == .setup(.ready))
    }

    @Test func setupWithNothingToShowGoesBackToResting() {
        #expect(SetupFlow.mode(showing: nil, over: .setup(.ready), isReady: true) == .resting)
        #expect(SetupFlow.mode(showing: nil, over: .resting, isReady: true) == .resting)
    }

    @Test func theChecklistFollowsEachChange() {
        let next = Setup.checklist([SetupRow(id: "a", title: "", why: "", state: .later)])
        #expect(SetupFlow.mode(showing: next, over: .setup(checklist), isReady: false) == .setup(next))
    }
}
