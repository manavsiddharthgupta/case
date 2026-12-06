import Foundation
@testable import NotchUI
import Testing

struct AutoHideTests {
    private let tick = Duration.milliseconds(20)

    private func wait(_ ticks: Int) async {
        try? await Task.sleep(for: tick * ticks)
    }

    @Test func hidesAfterAQuietWhile() async {
        let autoHide = AutoHide(after: tick)
        var hidden = 0
        autoHide.start { true } hide: { hidden += 1 }
        #expect(hidden == 0)
        for _ in 0 ..< 50 where hidden == 0 { await wait(1) }
        #expect(hidden == 1)
        #expect(!autoHide.isWaiting)
    }

    @Test func waitsWhileTheUserIsReadingThenHides() async {
        let autoHide = AutoHide(after: tick)
        var pointerOnCard = true, hidden = false
        autoHide.start { !pointerOnCard } hide: { hidden = true }
        await wait(5)
        #expect(!hidden && autoHide.isWaiting)
        pointerOnCard = false
        await wait(4)
        #expect(hidden)
    }

    @Test func cancellingMeansItNeverHides() async {
        let autoHide = AutoHide(after: tick)
        var hidden = false
        autoHide.start { true } hide: { hidden = true }
        autoHide.cancel()
        await wait(4)
        #expect(!hidden && !autoHide.isWaiting)
    }

    @Test func startingAgainRestartsTheClockAndHidesOnce() async {
        let autoHide = AutoHide(after: .milliseconds(60))
        var hidden = 0
        autoHide.start { true } hide: { hidden += 1 }
        try? await Task.sleep(for: .milliseconds(40))
        autoHide.start { true } hide: { hidden += 1 }
        try? await Task.sleep(for: .milliseconds(40))
        #expect(hidden == 0)
        try? await Task.sleep(for: .milliseconds(80))
        #expect(hidden == 1)
    }
}

struct QuietCardTests {
    private func model(_ status: Exchange.Status, mode: NotchModel.Mode, draft: String = "") -> (NotchModel, UUID) {
        let model = NotchModel()
        var exchange = Exchange(question: "find my resume")
        exchange.status = status
        model.exchanges = [exchange]
        model.mode = mode
        model.draft = draft
        return (model, exchange.id)
    }

    @Test(arguments: [
        (Exchange.Status.done, NotchModel.Mode.conversation, ""),
        (.stopped, .conversation, ""),
        (.failed("Claude stopped"), .conversation, ""),
        (.done, .typing, ""),
    ])
    func finishedAnswersLeftAloneAreQuiet(_ status: Exchange.Status, _ mode: NotchModel.Mode, _ draft: String) {
        let (model, id) = model(status, mode: mode, draft: draft)
        #expect(model.isQuiet(showing: id))
    }

    @Test(arguments: [
        (Exchange.Status.working, NotchModel.Mode.conversation, ""),
        (.done, .typing, "and the older one?"),
        (.done, .listening, ""),
        (.done, .hint("Didn't catch that"), ""),
        (.done, .resting, ""),
    ])
    func busyCardsAreNotQuiet(_ status: Exchange.Status, _ mode: NotchModel.Mode, _ draft: String) {
        let (model, id) = model(status, mode: mode, draft: draft)
        #expect(!model.isQuiet(showing: id))
    }

    @Test func aScreenshotWaitingToBeAskedAboutKeepsTheCardOpen() {
        let (model, id) = model(.done, mode: .typing)
        model.screenshot = Screenshot(url: URL(filePath: "/tmp/Screenshot.png"))
        #expect(!model.isQuiet(showing: id))
    }

    @Test func aNewerQuestionIsNeverHiddenByAnOlderClock() {
        let (model, oldID) = model(.done, mode: .conversation)
        model.exchanges.append(Exchange(question: "and open it"))
        model.exchanges[1].status = .done
        #expect(!model.isQuiet(showing: oldID))
    }
}
