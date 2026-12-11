import CaseCore
@testable import NotchUI
import Testing

struct WhatsAppLinkTests {
    @Test func theCodeScreenShowsWhileLinkingOrAfterItFails() {
        #expect(WhatsAppLink.linking(code: nil).showsCode, "getting a code")
        #expect(WhatsAppLink.linking(code: "2@abc").showsCode)
        #expect(WhatsAppLink.failed("The code ran out.").showsCode, "so Try again sits next to the steps")
        #expect(!WhatsAppLink.notConnected.showsCode)
        #expect(!WhatsAppLink.connected(number: "+91 98450 12345").showsCode)
    }

    @Test func linkingFollowsWhatTheHelperSays() {
        var link = WhatsAppLink.linking(code: nil)
        link = link.after(.notLinked)
        #expect(link == .linking(code: nil), "the helper starting unlinked doesn't close the code page")
        link = link.after(.code("2@first"))
        #expect(link == .linking(code: "2@first"))
        link = link.after(.code("2@second"))
        #expect(link == .linking(code: "2@second"), "a new code every 20 seconds")
        link = link.after(.disconnected)
        #expect(link == .linking(code: "2@second"))
        link = link.after(.connected(number: "+919845012345"))
        #expect(link == .connected(number: "+919845012345"))
    }

    @Test func failuresSayWhatHappenedAndKeepTheStepsShowing() {
        #expect(WhatsAppLink.linking(code: "2@a").after(.linkFailed(.timeout)) == .failed("The code ran out before it was scanned."))
        #expect(WhatsAppLink.linking(code: nil).after(.linkFailed(.offline)) == .failed("Case couldn't reach WhatsApp. Check your internet."))
        #expect(WhatsAppLink.linking(code: nil).after(.linkFailed(.error)) == .failed("Linking didn't work."))
        #expect(WhatsAppLink.linking(code: nil).after(.failed("already running")) == .failed("Case couldn't start WhatsApp."))
        #expect(WhatsAppLink.failed("x").after(.code("2@new")) == .linking(code: "2@new"), "Try again shows the new code")
        #expect(WhatsAppLink.linking(code: "2@a").afterHelperStopped == .failed("Case couldn't start WhatsApp."))
    }

    @Test func lateEventsCantReopenTheCodePage() {
        #expect(WhatsAppLink.notConnected.after(.code("2@late")) == .notConnected, "a code that arrives after Cancel")
        #expect(WhatsAppLink.notConnected.after(.linkFailed(.timeout)) == .notConnected)
        #expect(WhatsAppLink.connected(number: "+91").after(.linkFailed(.error)) == .connected(number: "+91"))
        #expect(WhatsAppLink.connected(number: "+91").after(.failed("oops")) == .connected(number: "+91"))
        #expect(WhatsAppLink.connected(number: "+91").afterHelperStopped == .connected(number: "+91"), "it restarts instead")
        #expect(WhatsAppLink.notConnected.afterHelperStopped == .notConnected)
    }

    @Test func connectedStaysThroughEverydayEventsUntilUnlinked() {
        let connected = WhatsAppLink.connected(number: "+91")
        let message = WhatsAppMessage(id: "1", chat: "c", sender: "s", time: .now)
        for event: WhatsAppEvent in [.disconnected, .message(message), .sent(id: "r"), .sendFailed(id: "r", reason: "x"), .code("2@x")] {
            #expect(connected.after(event) == connected)
        }
        #expect(connected.after(.notLinked) == .notConnected, "the session was gone when the helper started")
        #expect(connected.after(.loggedOut) == .notConnected, "removed from the phone's linked devices")
        #expect(WhatsAppLink.linking(code: "2@a").after(.loggedOut) == .notConnected)
    }

    @MainActor @Test func aNewWindowStartsNotConnectedWithNoApps() {
        let window = WindowModel()
        #expect(window.whatsApp == .notConnected)
        #expect(window.builtInApps.isEmpty)
    }
}

struct QRCodeTests {
    @Test func aCodeIsASquareImage() throws {
        let image = try #require(QRCode.image("2@Pz8xQ2tIbA==,ZmFrZS1rZXk=,c2VjcmV0,MTIzNA=="))
        #expect(image.width == image.height)
        #expect(image.width >= 21, "the smallest QR code is 21 squares")
    }

    @Test func longerTextMakesABiggerCode() throws {
        let short = try #require(QRCode.image("hi"))
        let long = try #require(QRCode.image(String(repeating: "x", count: 500)))
        #expect(long.width > short.width)
    }

    @Test func textWithAnyCharactersWorks() {
        #expect(QRCode.image("नमस्ते, ₹1,499 · émoji 🙂") != nil)
    }

    @Test func emptyTextStillMakesACode() {
        #expect(QRCode.image("") != nil)
    }

    @Test func tooMuchTextMakesNoCode() {
        #expect(QRCode.image(String(repeating: "x", count: 5_000)) == nil, "the page then keeps showing Getting a code…")
    }
}

struct IncomingMessageTests {
    private let message = IncomingMessage(id: "1", app: "WhatsApp", sender: "Priya", text: "Reached?", time: "now")

    @Test func theGreyLineSaysWhereAndWhen() {
        #expect(message.context == "WhatsApp · now")
    }

    @Test func aGroupIsNamed() {
        var group = message
        group.group = "Hampi trip"
        #expect(group.context == "WhatsApp · in Hampi trip · now")
    }

    @Test func waitingMessagesAreCountedOnlyWhenThereAreAny() {
        var more = message
        more.waiting = 2
        #expect(more.context == "WhatsApp · now · 2 more")
        more.waiting = 0
        #expect(more.context == "WhatsApp · now")
        more.waiting = -1
        #expect(more.context == "WhatsApp · now", "never a negative count")
    }

    @Test func aNewMessageStartsChoosingWithNoRepliesYet() {
        #expect(message.reply == .choosing)
        #expect(message.replies.isEmpty)
    }
}
