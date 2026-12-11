import CaseCore
import Foundation
import Testing

struct WhatsAppEventTests {
    @Test func everyEventTheHelperSendsIsRead() {
        #expect(WhatsAppEvent(line: #"{"event":"notLinked"}"#) == .notLinked)
        #expect(WhatsAppEvent(line: #"{"event":"qr","code":"2@abc,def"}"#) == .code("2@abc,def"))
        #expect(WhatsAppEvent(line: #"{"event":"connected","number":"+919845012345"}"#) == .connected(number: "+919845012345"))
        #expect(WhatsAppEvent(line: #"{"event":"linkFailed","reason":"timeout"}"#) == .linkFailed(.timeout))
        #expect(WhatsAppEvent(line: #"{"event":"linkFailed","reason":"offline"}"#) == .linkFailed(.offline))
        #expect(WhatsAppEvent(line: #"{"event":"loggedOut"}"#) == .loggedOut)
        #expect(WhatsAppEvent(line: #"{"event":"disconnected","reason":"replaced"}"#) == .disconnected)
        #expect(WhatsAppEvent(line: #"{"event":"sent","id":"r1"}"#) == .sent(id: "r1"))
        #expect(WhatsAppEvent(line: #"{"event":"sendFailed","id":"r1","reason":"no network"}"#) == .sendFailed(id: "r1", reason: "no network"))
        #expect(WhatsAppEvent(line: #"{"event":"error","reason":"already running"}"#) == .failed("already running"))
    }

    @Test func oddButReadableLinesFallBackSafely() {
        #expect(WhatsAppEvent(line: #"{"event":"linkFailed","reason":"something new"}"#) == .linkFailed(.error))
        #expect(WhatsAppEvent(line: #"{"event":"linkFailed"}"#) == .linkFailed(.error))
        #expect(WhatsAppEvent(line: #"{"event":"connected"}"#) == .connected(number: ""))
        #expect(WhatsAppEvent(line: #"{"event":"error"}"#) == .failed(""))
        #expect(WhatsAppEvent(line: #"{"event":"sendFailed","id":"r1"}"#) == .sendFailed(id: "r1", reason: ""))
        #expect(WhatsAppEvent(line: #"{"event":"qr","code":"A","extra":true}"#) == .code("A"), "new fields are ignored")
    }

    @Test func linesThatMeanNothingAreSkipped() {
        for line in ["", "   ", "not json", "{", #"{"event":"qr"}"#, #"{"event":"qr","code":""}"#, #"{"event":"sent"}"#,
                     #"{"event":"message"}"#, #"{"event":"somethingNew"}"#, #"{"code":"A"}"#, #"["event"]"#, #"{"event":7}"#] {
            #expect(WhatsAppEvent(line: line) == nil, "\(line)")
        }
    }

    @Test func aMessageComesWithEverythingCaseNeeds() throws {
        let line = #"""
            {"event":"message","message":{"id":"3EB0","chat":"120363@g.us","sender":"9198@s.whatsapp.net","senderName":"Priya",
            "isGroup":true,"fromMe":false,"mentionsMe":true,"repliesToMe":false,"kind":"voice","time":1765478400,"muted":true}}
            """#.replacingOccurrences(of: "\n", with: "")
        guard case .message(let message) = WhatsAppEvent(line: line) else { Issue.record("no message"); return }
        #expect(message == WhatsAppMessage(id: "3EB0", chat: "120363@g.us", sender: "9198@s.whatsapp.net", senderName: "Priya", isGroup: true,
                                           mentionsMe: true, kind: .voice, text: "", time: Date(timeIntervalSince1970: 1_765_478_400), muted: true))
    }

    @Test func aMessageWithOnlyTheRequiredFieldsIsRead() {
        let line = #"{"event":"message","message":{"id":"1","chat":"c","sender":"s","kind":"text","text":"Hi 👋\nsecond line","time":1}}"#
        guard case .message(let message) = WhatsAppEvent(line: line) else { Issue.record("no message"); return }
        #expect(message.text == "Hi 👋\nsecond line")
        #expect(!message.isGroup && !message.fromMe && !message.mentionsMe && !message.repliesToMe && !message.muted)
        #expect(message.senderName == nil)
    }

    @Test func aMessageOfAnUnknownKindOrMissingFieldsIsSkipped() {
        #expect(WhatsAppEvent(line: #"{"event":"message","message":{"id":"1","chat":"c","sender":"s","kind":"poll","time":1}}"#) == nil)
        #expect(WhatsAppEvent(line: #"{"event":"message","message":{"id":"1","chat":"c","kind":"text","time":1}}"#) == nil)
        #expect(WhatsAppEvent(line: #"{"event":"message","message":{"id":"1","chat":"c","sender":"s","kind":"text"}}"#) == nil)
    }
}

struct WhatsAppCommandTests {
    @Test func commandsAreOneLineOfJSON() {
        #expect(WhatsAppCommand.link.line == #"{"cmd":"link"}"#)
        #expect(WhatsAppCommand.cancel.line == #"{"cmd":"cancel"}"#)
        #expect(WhatsAppCommand.logout.line == #"{"cmd":"logout"}"#)
        #expect(WhatsAppCommand.send(id: "r1", chat: "9198@s.whatsapp.net", text: "Hi").line
                == #"{"chat":"9198@s.whatsapp.net","cmd":"send","id":"r1","text":"Hi"}"#)
    }

    @Test func aMessageWithNewLinesAndQuotesStaysOnOneLine() throws {
        let line = WhatsAppCommand.send(id: "r1", chat: "c", text: "Line one\nLine \"two\" 🙏 / done").line
        #expect(!line.contains("\n"))
        let back = try JSONDecoder().decode([String: String].self, from: Data(line.utf8))
        #expect(back["text"] == "Line one\nLine \"two\" 🙏 / done")
    }
}

struct WhatsAppContactsTests {
    @Test func contactsAndChatNamesAreRead() {
        let line = #"{"event":"contacts","id":"c1","contacts":[{"chat":"91@s.whatsapp.net","name":"Priya","number":"+91"},{"chat":"g@g.us","name":"Family","isGroup":true}]}"#
        #expect(WhatsAppEvent(line: line) == .contacts(id: "c1", [WhatsAppContact(chat: "91@s.whatsapp.net", name: "Priya", number: "+91"),
                                                                 WhatsAppContact(chat: "g@g.us", name: "Family", isGroup: true)]))
        #expect(WhatsAppEvent(line: #"{"event":"contacts","id":"c1"}"#) == .contacts(id: "c1", []), "no contacts yet")
        #expect(WhatsAppEvent(line: #"{"event":"contacts","contacts":[]}"#) == nil, "an answer must say what it answers")
        #expect(WhatsAppCommand.contacts(id: "c1").line == #"{"cmd":"contacts","id":"c1"}"#)
    }

    @Test func theHiddenIDAChatCameUnderIsRead() {
        let line = #"{"event":"message","message":{"id":"1","chat":"9198@s.whatsapp.net","chatLid":"98765@lid","sender":"s","kind":"text","time":1}}"#
        guard case .message(let message) = WhatsAppEvent(line: line) else { Issue.record("no message"); return }
        #expect(message.chatLID == "98765@lid")
    }

    @Test func anEmptyNameIsNoName() {
        let line = #"{"event":"message","message":{"id":"1","chat":"c","chatName":"","sender":"s","senderName":"","kind":"text","time":1}}"#
        guard case .message(let message) = WhatsAppEvent(line: line) else { Issue.record("no message"); return }
        #expect(message.chatName == nil && message.senderName == nil)
    }
}
