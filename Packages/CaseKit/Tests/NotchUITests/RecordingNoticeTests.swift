import AppKit
@testable import NotchUI
import Testing

struct RecordingNoticeTests {
    private let picture = NSImage(size: NSSize(width: 4, height: 3))

    private func recording(_ seconds: Int = 12, in folder: URL = .desktopDirectory) -> NoticeBoard.Recording {
        NoticeBoard.Recording(picture: picture, seconds: seconds, folder: folder)
    }

    @Test func itSaysHowLongAndWhere() {
        var board = NoticeBoard()
        board.recording(recording())
        _ = board.showNext(isFree: true)
        #expect(board.notice() == Notice(.recorded, title: "saved", detail: "0:12 · On your Desktop", picture: picture))
        #expect(board.lifetime == .seconds(5))
    }

    @Test(arguments: [(1, "0:01"), (65, "1:05"), (600, "10:00"), (3723, "1:02:03")])
    func theLengthReadsLikeAClock(seconds: Int, length: String) {
        #expect(recording(seconds, in: URL(filePath: "/tmp/Screenshots")).detail == "\(length) · In Screenshots")
    }

    @Test func aBusyNotchKeepsItWaitingWhateverIsCopied() {
        var board = NoticeBoard()
        board.recording(recording())
        let shownWhileBusy = board.showNext(isFree: false)
        #expect(!shownWhileBusy)
        _ = board.clipboardChanged(to: 9, now: .now + 600)
        let shownOnceFree = board.showNext(isFree: true)
        #expect(shownOnceFree)
        let closed = board.clipboardChanged(to: 10)
        #expect(!closed)
        #expect(board.notice()?.style == .recorded)
    }

    @Test func aScreenshotGoesInFrontAndTheRecordingComesBack() {
        var board = NoticeBoard()
        board.recording(recording())
        _ = board.showNext(isFree: true)
        board.screenshot(NoticeBoard.Screenshot(picture: nil, copiedByCase: true, clipboard: 1))
        #expect(board.notice()?.style == .copied)
        board.close()
        _ = board.showNext(isFree: true)
        #expect(board.notice()?.style == .recorded)
        board.close()
        #expect(board.isEmpty)
    }

    @Test func recordingsShowOneAfterTheOther() {
        var board = NoticeBoard()
        board.recording(recording(5))
        board.recording(recording(6))
        _ = board.showNext(isFree: true)
        #expect(board.notice()?.detail.hasPrefix("0:05") == true)
        board.close()
        _ = board.showNext(isFree: true)
        #expect(board.notice()?.detail.hasPrefix("0:06") == true)
    }
}
