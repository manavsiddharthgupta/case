import Foundation
@testable import NotchUI
import Testing

struct NoticeBoardTests {
    private let now = Date(timeIntervalSinceReferenceDate: 817_000_000)

    private func file(_ name: String, _ label: String = "Bill", amount: String? = "₹649", minutesAgo: Double = 0) -> NoticeBoard.SavedFile {
        NoticeBoard.SavedFile(file: name, title: name, label: label, amount: amount, arrived: now.addingTimeInterval(-minutesAgo * 60))
    }

    @Test func oneFileWhenTheNotchIsFree() {
        var board = NoticeBoard()
        board.saved(file("Airtel bill, due 3 Dec"))
        let result1 = board.showNext(isFree: true)
        #expect(result1)
        #expect(board.notice(now: now) == Notice(.saved, title: "Airtel bill, due 3 Dec", detail: "Bill · ₹649 · noted"))
        #expect(board.lifetime == .seconds(10))
    }

    @Test func aNoteHasNoAmount() {
        var board = NoticeBoard()
        board.saved(file("Paper \"Attention Is All You Need\"", "Paper", amount: nil))
        _ = board.showNext(isFree: true)
        #expect(board.notice(now: now)?.detail == "Paper · noted")
    }

    @Test func busyMeansWait() {
        var board = NoticeBoard()
        board.saved(file("Airtel bill"))
        let result2 = board.showNext(isFree: false)
        #expect(!result2)
        #expect(board.notice(now: now) == nil)
        #expect(!board.isEmpty)
        let result3 = board.showNext(isFree: true)
        #expect(result3)
    }

    @Test func filesThatPileUpWhileBusyBecomeOne() {
        var board = NoticeBoard()
        for name in ["Airtel bill", "Swiggy order", "Paper"] { board.saved(file(name)) }
        _ = board.showNext(isFree: true)
        #expect(board.notice(now: now) == Notice(.saved, title: "3 files", detail: "Airtel bill · ₹649\nSwiggy order · ₹649\nPaper · ₹649"))
    }

    @Test func moreThanFitSayHowManyMore() {
        var board = NoticeBoard()
        for number in 1 ... 6 { board.saved(file("File \(number)", amount: nil)) }
        _ = board.showNext(isFree: true)
        #expect(board.notice(now: now)?.title == "6 files")
        #expect(board.notice(now: now)?.detail == "File 1\nFile 2\nand 4 more")
    }

    @Test func aFileArrivingWhileOneShowsJoinsIt() {
        var board = NoticeBoard()
        board.saved(file("Airtel bill"))
        _ = board.showNext(isFree: true)
        board.saved(file("Swiggy order"))
        #expect(board.notice(now: now)?.title == "2 files")
        let result4 = board.undo()
        #expect(result4 == ["Airtel bill", "Swiggy order"])
    }

    @Test func lateOnesSaySo() {
        var board = NoticeBoard()
        board.saved(file("Airtel bill", minutesAgo: 120))
        _ = board.showNext(isFree: true)
        #expect(board.notice(now: now)?.detail.hasPrefix("Bill · ₹649 · noted ") == true)
        #expect(board.notice(now: now)?.detail == "Bill · ₹649 · noted 2 hr ago")
    }

    @Test func undoRemovesEveryFileInTheNotice() {
        var board = NoticeBoard()
        board.saved(file("a"))
        board.saved(file("b"))
        _ = board.showNext(isFree: true)
        let result5 = board.undo()
        #expect(result5 == ["a", "b"])
        #expect(board.notice(now: now) == Notice(.removed, title: "Removed from notes"))
        #expect(board.lifetime == .seconds(1.5))
        let result6 = board.undo()
        #expect(result6.isEmpty, "a second Undo does nothing")
        board.close()
        #expect(board.isEmpty)
    }

    @Test func closingKeepsWhatWasSaved() {
        var board = NoticeBoard()
        board.saved(file("a"))
        _ = board.showNext(isFree: true)
        board.close()
        #expect(board.isEmpty)
        let result7 = board.showNext(isFree: true)
        #expect(!result7)
    }

    @Test func aLockedFile() {
        var board = NoticeBoard()
        board.locked("HDFC statement.pdf")
        _ = board.showNext(isFree: true)
        #expect(board.notice(now: now) == Notice(.problem, title: "HDFC statement.pdf", detail: "Locked with a password, so Case couldn't read it"))
        let result8 = board.undo()
        #expect(result8.isEmpty)
    }

    @Test func savedFilesComeBeforeLockedOnes() {
        var board = NoticeBoard()
        board.locked("statement.pdf")
        board.saved(file("Airtel bill"))
        var order: [Notice.Style] = []
        while board.showNext(isFree: true) {
            order.append(board.notice(now: now)!.style)
            board.close()
        }
        #expect(order == [.saved, .problem])
    }

    @Test func nothingToShow() {
        var board = NoticeBoard()
        let result14 = board.showNext(isFree: true)
        #expect(!result14)
        #expect(board.notice(now: now) == nil)
        #expect(board.undo().isEmpty)
    }

    // MARK: Messages from watched apps

    private func message(_ app: String, _ count: Int?, sender: String? = nil, text: String? = nil) -> NoticeBoard.Message {
        NoticeBoard.Message(bundleID: "id." + app, app: app, count: count, sender: sender, text: text)
    }

    @Test func oneAppsMessagesCanBeOpened() {
        var board = NoticeBoard()
        board.message(message("WhatsApp", 2))
        _ = board.showNext(isFree: true)
        #expect(board.notice(now: now) == Notice(.message, title: "WhatsApp", detail: "2 new messages"))
        #expect(board.appToOpen == "id.WhatsApp")
        #expect(board.lifetime == .seconds(8))
    }

    @Test func aDotSaysNewMessages() {
        var board = NoticeBoard()
        board.message(message("Slack", nil))
        _ = board.showNext(isFree: true)
        #expect(board.notice(now: now)?.detail == "New messages")
    }

    @Test func oneMessageWithItsWordsShowsWhoWrote() {
        var board = NoticeBoard()
        board.message(message("Messages", 1, sender: "Priya", text: "Sending the deck now"))
        _ = board.showNext(isFree: true)
        #expect(board.notice(now: now) == Notice(.message, title: "Priya", detail: "Messages · Sending the deck now"))
    }

    @Test func moreWithWordsShowsTheNewestAndHowMany() {
        var board = NoticeBoard()
        board.message(message("WhatsApp", 1, sender: "Priya", text: "Hi"))
        _ = board.showNext(isFree: true)
        board.message(message("WhatsApp", 1, sender: "Rahul", text: "Booked!"))
        #expect(board.notice(now: now) == Notice(.message, title: "Rahul", detail: "WhatsApp · 2 new · Booked!"))
    }

    @Test func moreFromTheSameAppAddsUp() {
        var board = NoticeBoard()
        board.message(message("WhatsApp", 1))
        _ = board.showNext(isFree: true)
        board.message(message("WhatsApp", 2))
        #expect(board.notice(now: now)?.detail == "3 new messages")
    }

    @Test func severalAppsBecomeOneListWithNoOpenButton() {
        var board = NoticeBoard()
        board.message(message("WhatsApp", 3))
        board.message(message("Slack", nil))
        _ = board.showNext(isFree: true)
        #expect(board.notice(now: now) == Notice(.messages, title: "New messages", detail: "WhatsApp · 3 new messages\nSlack · New messages"))
        #expect(board.appToOpen == nil)
    }

    @Test func messagesGoBeforeFiles() {
        var board = NoticeBoard()
        board.saved(file("Airtel bill"))
        board.message(message("WhatsApp", 1))
        _ = board.showNext(isFree: true)
        #expect(board.notice(now: now)?.style == .message)
        board.close()
        _ = board.showNext(isFree: true)
        #expect(board.notice(now: now)?.style == .saved)
    }
}
