import AppKit
@testable import NotchUI
import Testing

struct ScreenshotNoticeTests {
    private let now = Date(timeIntervalSinceReferenceDate: 817_000_000)
    private let picture = NSImage(size: NSSize(width: 4, height: 3))

    private func shot(_ clipboard: Int, copiedByCase: Bool = true, secondsAgo: TimeInterval = 0) -> NoticeBoard.Screenshot {
        NoticeBoard.Screenshot(picture: picture, copiedByCase: copiedByCase, clipboard: clipboard, taken: now - secondsAgo)
    }

    private func file(_ name: String) -> NoticeBoard.SavedFile {
        NoticeBoard.SavedFile(file: name, title: name, label: "Bill", amount: "₹649", arrived: now)
    }

    @Test func aCopiedScreenshotSaysSo() {
        var board = NoticeBoard()
        board.screenshot(shot(1))
        let result1 = board.showNext(isFree: true)
        #expect(result1)
        #expect(board.notice(now: now) == Notice(.copied, title: "copied to your clipboard", detail: "Paste it anywhere with ⌘V", picture: picture))
        #expect(board.lifetime == .seconds(5))
    }

    @Test func oneTakenStraightToTheClipboardIsAlreadyThere() {
        var board = NoticeBoard()
        board.screenshot(shot(1, copiedByCase: false))
        _ = board.showNext(isFree: true)
        #expect(board.notice(now: now)?.title == "on your clipboard")
    }

    @Test func aBusyNotchKeepsItWaiting() {
        var board = NoticeBoard()
        board.screenshot(shot(1))
        let result2 = board.showNext(isFree: false)
        #expect(!result2)
        #expect(!board.isEmpty)
        #expect(board.notice(now: now) == nil)
        let result3 = board.showNext(isFree: true)
        #expect(result3)
    }

    @Test func onlyTheNewestWaitingScreenshotIsShown() {
        var board = NoticeBoard()
        board.screenshot(shot(1))
        board.screenshot(NoticeBoard.Screenshot(picture: nil, copiedByCase: false, clipboard: 2, taken: now))
        _ = board.showNext(isFree: true)
        #expect(board.notice(now: now)?.title == "on your clipboard")
        board.close()
        let result4 = board.showNext(isFree: true)
        #expect(!result4)
        #expect(board.isEmpty)
    }

    @Test func aNewScreenshotReplacesTheOneShowing() {
        var board = NoticeBoard()
        board.screenshot(shot(1))
        _ = board.showNext(isFree: true)
        board.screenshot(shot(2, copiedByCase: false))
        #expect(board.notice(now: now)?.title == "on your clipboard")
        board.close()
        #expect(board.isEmpty)
    }

    @Test func aScreenshotGoesInFrontOfAFileNoticeThatThenComesBack() {
        var board = NoticeBoard()
        board.saved(file("Airtel bill"))
        _ = board.showNext(isFree: true)
        board.screenshot(shot(1))
        #expect(board.notice(now: now)?.style == .copied)
        let result5 = board.undo()
        #expect(result5.isEmpty)
        board.close()
        let result6 = board.showNext(isFree: true)
        #expect(result6)
        #expect(board.notice(now: now)?.title == "Airtel bill")
    }

    @Test func aScreenshotGoesInFrontOfALockedFileToo() {
        var board = NoticeBoard()
        board.locked("statement.pdf")
        board.locked("other.pdf")
        _ = board.showNext(isFree: true)
        board.screenshot(shot(1))
        board.close()
        _ = board.showNext(isFree: true)
        #expect(board.notice(now: now)?.title == "statement.pdf")
    }

    @Test func aWaitingScreenshotGoesFirst() {
        var board = NoticeBoard()
        board.saved(file("Airtel bill"))
        board.screenshot(shot(1))
        _ = board.showNext(isFree: true)
        #expect(board.notice(now: now)?.style == .copied)
    }

    @Test func somethingElseCopiedClosesTheNotice() {
        var board = NoticeBoard()
        board.screenshot(shot(1))
        _ = board.showNext(isFree: true)
        let result7 = board.clipboardChanged(to: 1, now: now)
        #expect(!result7)
        #expect(board.isShowing)
        let result8 = board.clipboardChanged(to: 2, now: now)
        #expect(result8)
        #expect(!board.isShowing)
        #expect(board.isEmpty)
    }

    @Test func somethingElseCopiedDropsAWaitingScreenshot() {
        var board = NoticeBoard()
        board.screenshot(shot(1))
        let result9 = board.clipboardChanged(to: 2, now: now)
        #expect(!result9)
        #expect(board.isEmpty)
        let result10 = board.showNext(isFree: true)
        #expect(!result10)
    }

    @Test func aScreenshotWaitingOverAMinuteIsDropped() {
        var board = NoticeBoard()
        board.screenshot(shot(1, secondsAgo: 30))
        _ = board.clipboardChanged(to: 1, now: now)
        #expect(!board.isEmpty)
        board.screenshot(shot(1, secondsAgo: 61))
        _ = board.clipboardChanged(to: 1, now: now)
        #expect(board.isEmpty)
    }

    @Test func aClipboardChangeLeavesFileNoticesAlone() {
        var board = NoticeBoard()
        board.saved(file("Airtel bill"))
        _ = board.showNext(isFree: true)
        let result11 = board.clipboardChanged(to: 9, now: now)
        #expect(!result11)
        #expect(board.notice(now: now)?.title == "Airtel bill")
    }
}
