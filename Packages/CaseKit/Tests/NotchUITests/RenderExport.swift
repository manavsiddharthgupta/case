import AppKit
import CaseCore
@testable import NotchUI
import SwiftUI
import Testing

@MainActor
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CASE_RENDER"] != nil))
struct RenderExport {
    private let folder = URL(filePath: ProcessInfo.processInfo.environment["CASE_RENDER"] ?? "/tmp")

    private func save(_ view: some View, _ name: String, scale: CGFloat = 2) throws {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, .dark))
        renderer.scale = scale
        let image = try #require(renderer.cgImage)
        let data = try #require(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
        try data.write(to: folder.appending(path: name + ".png"))
    }

    @Test func cursor() throws {
        let pair = HStack(spacing: 0) {
            CaseCursorView().padding(20).background(.white)
            CaseCursorView().padding(20).background(Color(white: 0.12))
        }
        try save(pair, "cursor", scale: 4)
    }

    @Test func marks() throws {
        try save(CaseMark().frame(width: 256, height: 256).padding(40).background(.black), "mark-large")
        try save(CaseMark().frame(width: 12, height: 12).padding(8).background(.black), "mark-notch", scale: 8)
    }

    @Test func fileCard() throws {
        let file = FileRef(url: URL(filePath: NSHomeDirectory() + "/Developer/case/README.md"), folder: "Developer › case")
        let view = VStack(alignment: .leading, spacing: 8) {
            Text("Found it: your resume is a PDF from 25 Nov. Want me to open it?").font(Theme.body).foregroundStyle(Theme.ink)
            FileCard(file: file) { _ in }
        }
        .padding(16)
        .frame(width: 400)
        .background(.black)
        try save(view, "file-card")
    }

    @Test func states() throws {
        func notch(pointing: Bool = false, _ setup: (NotchModel, Confirmations) -> Void) -> some View {
            let model = NotchModel(), confirmations = Confirmations()
            model.notchSize = CGSize(width: 180, height: 32)
            setup(model, confirmations)
            return NotchView(model: model, confirmations: confirmations, pointing: pointing) { _ in }
                .frame(width: 680, height: 300)
                .background(Color(white: 0.85))
        }
        try save(notch { model, _ in model.mode = .resting }, "resting")
        try save(notch { model, _ in
            var exchange = Exchange(question: "What's the weather in Delhi?")
            exchange.append("It's **24°C** and clear in Delhi right now, from weather.com.")
            exchange.running("Searching the web")
            exchange.status = .working
            model.exchanges = [exchange]
            model.mode = .conversation
        }, "working")
        try save(notch { model, _ in
            var exchange = Exchange(question: "What's the weather in Delhi?")
            exchange.append("It's **24°C** and clear in Delhi right now, from weather.com.")
            exchange.status = .done
            model.exchanges = [exchange]
            model.mode = .conversation
        }, "done")
        try save(notch { model, _ in
            var exchange = Exchange(question: "What's the weather in Delhi?")
            exchange.status = .working
            model.exchanges = [exchange]
            model.mode = .conversation
            model.hide()
        }, "hidden, still answering")
        try save(notch { model, _ in
            var exchange = Exchange(question: "What's the weather in Delhi?")
            exchange.append("It's 24°C.")
            exchange.status = .done
            model.exchanges = [exchange]
            model.mode = .conversation
            model.hide()
        }, "hidden, answer ready")
        try save(notch { model, _ in
            model.recording = .sample
            var exchange = Exchange(question: "What's the weather in Delhi?")
            exchange.status = .working
            model.exchanges = [exchange]
            model.mode = .conversation
            model.hide()
        }, "hidden during a meeting, still answering")
        try save(notch { model, _ in
            model.recording = Recording(name: "Google Meet", started: .now - 3_725)
            var exchange = Exchange(question: "What's the weather in Delhi?")
            exchange.status = .done
            model.exchanges = [exchange]
            model.mode = .conversation
            model.hide()
        }, "hidden during a long meeting, answer ready")
        try save(notch { model, _ in model.recording = .sample }, "meeting 1 recording")
        try save(notch(pointing: true) { model, _ in model.recording = .sample }, "meeting 2 pointed at")
        try save(notch(pointing: true) { model, _ in
            model.recording = Recording(name: "Google Meet", started: .now - 724, pausedFor: 60, pausedAt: .now - 30)
        }, "meeting 3 paused, pointed at")
        try save(notch { model, _ in
            model.recording = Recording(name: "Google Meet", started: .now - 724, pausedAt: .now - 30)
        }, "meeting 4 paused")
        try save(notch { model, _ in
            model.recording = .sample
            var exchange = Exchange(question: "What did Saurabh say about the login API?")
            exchange.append("He said the PMS team will send the login API details by **Friday**.")
            exchange.status = .done
            model.exchanges = [exchange]
            model.mode = .conversation
        }, "meeting 5 during a chat")
    }

    // The approval inside the chat, what's left of it once answered, a hint in the chat, and a message Case sent.
    @Test func chatFlow() async throws {
        let pay = CaseCore.Confirmation(title: "Pay ₹1,499", detail: "Chrome · Amazon checkout")
        let before = "It's in your cart: Spigen Liquid Air, ₹1,499, arriving Tuesday. I've gone to checkout."
        func notch(_ model: NotchModel, _ confirmations: Confirmations = Confirmations(), height: CGFloat = 320) -> some View {
            NotchView(model: model, confirmations: confirmations) { _ in }.frame(width: 680, height: height).background(Color(white: 0.85))
        }
        func chat(_ question: String, _ change: (inout Exchange) -> Void) -> NotchModel {
            let model = NotchModel()
            var exchange = Exchange(question: question)
            change(&exchange)
            model.exchanges = [exchange]
            model.mode = .conversation
            return model
        }
        func asking(_ confirmation: CaseCore.Confirmation, _ answer: String, _ name: String) async throws {
            let confirmations = Confirmations(returnDelay: .zero)
            let model = chat("order the phone case in my Amazon cart") {
                $0.append(answer)
                $0.start(Step(id: "t1", name: "screen_click", app: "Chrome", label: "Clicking Place your order"))
                $0.ask(confirmation, on: "t1")
            }
            let waiting = Task { await confirmations.ask(confirmation) }
            for _ in 0..<5 { await Task.yield() }
            try saveDrawn(notch(model, confirmations), name)
            waiting.cancel()
        }
        try await asking(pay, before, "1 approval inside the chat")
        try await asking(pay, "", "1b approval before Case wrote anything")
        try await asking(CaseCore.Confirmation(title: "Place your order and pay ₹12,499.00 with UPI",
                                               detail: "Google Chrome · Amazon.in Checkout – Secure – Review your order and payment"),
                         before, "1c approval with long names")
        try saveDrawn(notch(chat("order the phone case in my Amazon cart") {
            $0.append(before)
            $0.start(Step(id: "t1", name: "screen_click", app: "Chrome", label: "Clicking Place your order"))
            $0.ask(pay, on: "t1")
            $0.decide("t1", allowed: true)
            $0.finish("t1", failed: false)
            $0.append("Ordered. It arrives Tuesday, and the receipt is in your email.")
            $0.status = .done
        }), "2 after Allow, the answer carries on")
        try saveDrawn(notch(chat("order the phone case in my Amazon cart") {
            $0.append(before)
            $0.start(Step(id: "t1", name: "screen_click", app: "Chrome", label: "Clicking Place your order"))
            $0.ask(pay, on: "t1")
            $0.decide("t1", allowed: false)
            $0.finish("t1", failed: true)
            $0.append("Okay, I didn't order it. It's still in your cart.")
            $0.status = .done
        }), "3 after Cancel")
        let errored = chat("what's on my calendar tomorrow?") {
            $0.append("Two things: standup at 10:00 and lunch with Rahul at 1:30.")
            $0.status = .done
        }
        errored.chatHint = ChatHint("Didn't catch that. Hold ⌥⌘ while you speak.", isError: true)
        try saveDrawn(notch(errored, height: 220), "4 an error while a chat is open, in the chat")
        let starting = chat("what's on my calendar tomorrow?") {
            $0.append("Two things: standup at 10:00 and lunch with Rahul at 1:30.")
            $0.status = .done
        }
        starting.chatHint = ChatHint("Case is still starting. Try again in a moment.", isError: false)
        try saveDrawn(notch(starting, height: 220), "4b not an error, in the chat")
        let alone = NotchModel()
        alone.mode = .hint("Didn't catch that. Hold ⌥⌘ while you speak.")
        try saveDrawn(notch(alone, height: 140), "5 an error with no chat open")
        func sent(_ id: String, to name: String, failed: Bool = false) -> (inout Exchange) -> Void {
            { exchange in
                exchange.start(Step(id: id, name: "whatsapp_send", app: "WhatsApp", label: "Sending on WhatsApp to \(name)"))
                exchange.record(StepOutcome(failed ? "couldn't send to \(name)" : "sent to \(name)", failed: failed), on: id)
                exchange.finish(id, failed: failed)
            }
        }
        try saveDrawn(notch(chat("tell mom I'm stuck in traffic, 20 min") {
            sent("t1", to: "Mom")(&$0)
            $0.append("Done, told her you're stuck in traffic and will be 20 minutes.")
            $0.status = .done
        }, height: 240), "7 WhatsApp, replied from the chat")
        try saveDrawn(notch(chat("tell Rahul and Priya the train is at 6:40") {
            sent("t1", to: "Rahul")(&$0)
            sent("t2", to: "Priya", failed: true)(&$0)
            $0.append("Told Rahul. Priya's didn't go through: WhatsApp wasn't connected. Want me to try again?")
            $0.status = .done
        }, height: 260), "7b two sends, one failed")
        let mom = WhatsAppMessage(id: "m", chat: "mom@s.whatsapp.net", chatName: "Mom", sender: "mom@s.whatsapp.net", senderName: "Mom",
                                  text: "Reached? When will you be home", time: .now)
        let typing = NotchModel()
        typing.replyingTo = mom
        typing.mode = .typing
        typing.draft = "say I'm on my way"
        try saveDrawn(notch(typing, height: 180), "9 typing a reply, the quote above")
        let talking = NotchModel()
        talking.replyingTo = mom
        talking.mode = .listening
        talking.heard = "tell her I'm stuck in traffic, 20 min"
        try saveDrawn(notch(talking, height: 180), "9b talking a reply, the quote above")
        try saveDrawn(notch(chat("say I'm on my way") {
            $0.repliesTo = QuotedMessage(mom)
            sent("t1", to: "Mom")(&$0)
            $0.append("Done, told her you're on your way.")
            $0.status = .done
        }, height: 260), "10 after sending, the quote stays above")
        let hampi = WhatsAppMessage(id: "g", chat: "hampi@g.us", chatName: "Hampi trip", sender: "rahul@s.whatsapp.net", senderName: "Rahul Verma",
                                    isGroup: true, text: "Okay so for Saturday: the train is at 6:40 from Yeshwantpur, Rahul is bringing the tent "
                                        + "and I'll bring food for everyone", time: .now)
        let group = NotchModel()
        group.replyingTo = hampi
        group.mode = .typing
        group.draft = "check hotel prices in Hampi for Saturday and tell him"
        try saveDrawn(notch(group, height: 180), "11 a long group message, cut to one line")
        func replied(_ line: IncomingMessage) -> NotchModel {
            let model = chat("say I'm on my way") {
                $0.repliesTo = QuotedMessage(mom)
                sent("t1", to: "Mom")(&$0)
                $0.append("Done, told her you're on your way.")
                $0.status = .done
            }
            model.messageInChat = line
            return model
        }
        try saveDrawn(notch(replied(IncomingMessage(id: "2", app: "WhatsApp", sender: "Mom", text: "ok where are you", time: "now")), height: 320),
                      "12 her answer comes in while the chat is open")
        try saveDrawn(notch(replied(IncomingMessage(id: "3", app: "WhatsApp", sender: "Rahul Verma", group: "Hampi trip",
                                                    text: "Okay so for Saturday: the train is at 6:40 from Yeshwantpur, so leave home by 5:45. "
                                                        + "Rahul is bringing the tent and the stove, Priya has the snacks",
                                                    time: "2 min", waiting: 1)), height: 340),
                      "12b a long group message with another waiting")
        let again = NotchModel()
        again.exchanges = replied(IncomingMessage(id: "2", app: "WhatsApp", sender: "Mom", text: "", time: "now")).exchanges
        again.replyingTo = WhatsAppMessage(id: "m2", chat: "mom@s.whatsapp.net", chatName: "Mom", sender: "mom@s.whatsapp.net", senderName: "Mom",
                                           text: "ok where are you", time: .now)
        again.mode = .typing
        again.draft = "say 10 min away, near the metro"
        try saveDrawn(notch(again, height: 320), "12c ⌥⌘ quotes it, reply again")
        // A chat saved and opened again in the window, through the same file the app writes.
        let folder = FileManager.default.temporaryDirectory.appending(path: "chats-\(UUID().uuidString)", directoryHint: .isDirectory)
        let reopened = chat("say I'm on my way") {
            $0.repliesTo = QuotedMessage(mom)
            sent("t1", to: "Mom")(&$0)
            $0.append("Done, told her you're on your way.")
            $0.status = .done
        }
        var order = Exchange(question: "order the phone case in my Amazon cart")
        order.append(before)
        order.start(Step(id: "t2", name: "screen_click", app: "Chrome", label: "Clicking Place your order"))
        order.ask(pay, on: "t2")
        order.decide("t2", allowed: true)
        order.finish("t2", failed: false)
        order.append("Ordered. It arrives Tuesday, and the receipt is in your email.")
        order.status = .done
        ChatStore(folder: folder).save(ChatLog.Chat(id: "saved", turns: (reopened.exchanges + [order]).map(ChatLog.Turn.init)))
        let opened = NotchModel(), window = WindowModel()
        opened.exchanges = try #require(ChatStore(folder: folder).load().first).turns.map(Exchange.init)
        window.page = .chat
        try saveDrawn(CaseWindowView(model: opened, window: window).frame(width: 1180, height: 760), "12 window, a chat reopened from its file")
        let fallback = Confirmations(returnDelay: .zero)
        let waiting = Task { await fallback.ask(pay) }
        for _ in 0..<5 { await Task.yield() }
        try saveDrawn(notch(NotchModel(), fallback, height: 200), "8 approval with no chat on screen, on its own")
        waiting.cancel()
    }

    // Steps as the real chat draws them: one line shape, a count on a line of several, one thing pulsing at a time.
    @Test func stepsByApp() throws {
        func notch(_ question: String, working: Bool = false, height: CGFloat = 270, _ change: (inout Exchange) -> Void) throws -> some View {
            let model = NotchModel()
            var exchange = Exchange(question: question)
            change(&exchange)
            exchange.status = working ? .working : .done
            model.exchanges = [exchange]
            model.mode = .conversation
            return NotchView(model: model, confirmations: Confirmations()) { _ in }.frame(width: 680, height: height).background(Color(white: 0.85))
        }
        let searchCount = Step.Count(one: "%d search", many: "%d searches")
        let sendCount = Step.Count(one: "sent %d message", many: "sent %d messages", failed: "%d didn't send")
        func search(_ id: String, _ query: String, sites: [String], state: Step.State = .done) -> Step {
            Step(id: id, name: "WebSearch", app: "Web", label: "Searching “\(query)”", state: state, summary: "Searched “\(query)”",
                 count: searchCount, sites: state == .done ? sites : nil)
        }
        func send(_ id: String, to name: String, failed: Bool = false) -> Step {
            Step(id: id, name: "whatsapp_send", app: "WhatsApp", label: "Sending on WhatsApp to \(name)", state: failed ? .failed : .done,
                 outcome: failed ? "couldn't send to \(name)" : "sent to \(name)", summary: "Sent to \(name)", count: sendCount)
        }
        let long = "Delhi to Mysuru trains Sunday overnight sleeper class fares"
        let first = search("s1", "Delhi to Mysuru trains Sunday", sites: ["en.wikipedia.org", "railyatri.in", "indianrail.gov.in", "trainman.in", "erail.in"])
        let second = search("s2", long, sites: ["trainman.in", "erail.in"])
        try saveDrawn(try notch("delhi to mysuru trains on sunday?", working: true, height: 200) { _ in }, "1 working, before anything happens")
        try saveDrawn(try notch("delhi to mysuru trains on sunday?", working: true) {
            $0.parts = [.step(first), .step(search("s2", long, sites: [], state: .running))]
        }, "2 a step running, the same words as when it's done")
        try saveDrawn(try notch("delhi to mysuru trains on sunday?") {
            $0.parts = [.step(search("s1", long, sites: ["en.wikipedia.org", "railyatri.in", "indianrail.gov.in", "trainman.in", "erail.in",
                                                        "irctc.co.in"]))]
            $0.append("The **Karnataka Express** leaves New Delhi at 8:15 PM Sunday and reaches Bengaluru Tuesday morning; change there for Mysuru.")
        }, "3 one step, no arrow, long words wrap")
        try saveDrawn(try notch("delhi to mysuru trains on sunday? tell mom") {
            $0.parts = [.step(first), .step(second), .step(send("w1", to: "Mom"))]
            $0.append("The Karnataka Express leaves at 8:15 PM Sunday. I told her.")
        }, "4 several in one app, a count")
        try saveDrawn(VStack(alignment: .leading, spacing: 8) {
            StepGroupLine(group: StepGroup(steps: [first, second]), isOpen: true)
            StepGroupLine(group: StepGroup(steps: [send("w1", to: "Mom")]))
        }.padding(24).frame(width: 600, alignment: .leading).background(Theme.surface), "5 several opened, each one, with its own sites")
        try saveDrawn(VStack(alignment: .leading, spacing: 8) {
            StepGroupLine(group: StepGroup(steps: [send("w1", to: "Rahul"), send("w2", to: "Priya", failed: true)]), isOpen: true)
        }.padding(24).frame(width: 600, alignment: .leading).background(Theme.surface), "6 several with one failed")
        try saveDrawn(try notch("remind me to call the CA on Friday at 10") {
            $0.parts = [.step(Step(id: "r1", name: "reminders_add", app: "Reminders", label: "Setting a reminder", state: .done,
                                   summary: "Set a reminder", card: Step.Card(.reminder, title: "Call the CA", detail: "Fri, 19 Dec, 10:00 AM")))]
            $0.append("Done. I'll remind you Friday at 10.")
        }, "7 Reminders, the reminder it set")
        try saveDrawn(try notch("note that the Goa flight is booked for 12 Jan") {
            $0.parts = [.step(Step(id: "n1", name: "notes_add", app: "Notes", label: "Saving a note", state: .done, summary: "Saved a note",
                                   card: Step.Card(.note, title: "Booked the Goa flight for 12 Jan", detail: "Goa trip")))]
            $0.append("Saved it to Goa trip.")
        }, "8 Notes, the note it saved")
    }

    // Helpers as the real chat draws them: one line while working, counted when done, opened to show every step.
    @Test func helpers() async throws {
        func notch(_ question: String, working: Bool = false, confirmations: Confirmations = Confirmations(), height: CGFloat = 280,
                   _ change: (inout Exchange) -> Void) throws -> some View {
            let model = NotchModel()
            var exchange = Exchange(question: question)
            change(&exchange)
            exchange.status = working ? .working : .done
            model.exchanges = [exchange]
            model.mode = .conversation
            return NotchView(model: model, confirmations: confirmations) { _ in }.frame(width: 680, height: height).background(Color(white: 0.85))
        }
        let searchCount = Step.Count(one: "%d search", many: "%d searches")
        let readCount = Step.Count(one: "read %d page", many: "read %d pages")
        func search(_ id: String, _ query: String, _ sites: [String]) -> Step {
            Step(id: id, name: "WebSearch", app: "Web", label: "Searching “\(query)”", state: .done, summary: "Searched “\(query)”",
                 count: searchCount, sites: sites)
        }
        func read(_ id: String, _ site: String, state: Step.State = .done) -> Step {
            Step(id: id, name: "WebFetch", app: "Web", label: "Reading \(site)", state: state, summary: "Read \(site)", count: readCount,
                 sites: [site])
        }
        let research = [search("s1", "best dosa Indiranagar", ["zomato.com", "lbb.in"]), read("f1", "zomato.com"), read("f2", "timesofindia.com"),
                        search("s2", "Rameshwaram Cafe timings", ["reddit.com"]), read("f3", "reddit.com"), read("f4", "tripadvisor.in")]
        let answer = "**Rameshwaram Cafe** is the busiest, best for ghee podi dosa. **Benne Dose** is quieter and open late."
        try saveDrawn(try notch("find me the best dosa place near Indiranagar", working: true, height: 200) {
            $0.parts = [.step(Step(id: "h", name: "Agent", app: "Research", label: "Find dosa places in Indiranagar",
                                   inner: Array(research.prefix(2)) + [read("f2", "timesofindia.com", state: .running)]))]
        }, "1 research, working on its own")
        let done = Step(id: "h", name: "Agent", app: "Research", label: "Find dosa places in Indiranagar", state: .done, inner: research)
        try saveDrawn(try notch("find me the best dosa place near Indiranagar") {
            $0.parts = [.step(done)]
            $0.append(answer)
        }, "2 research done, one line")
        try saveDrawn(VStack(alignment: .leading, spacing: 8) {
            HelperLine(step: done, working: false, isOpen: true)
        }.padding(24).frame(width: 600, alignment: .leading).background(Theme.surface), "3 research opened, every step it took")
        let confirmations = Confirmations(returnDelay: .zero)
        let pay = CaseCore.Confirmation(title: "Pay ₹1,499", detail: "Chrome · Amazon checkout")
        let waiting = Task { await confirmations.ask(pay) }
        for _ in 0..<5 { await Task.yield() }
        let clicks = Step.Count(one: "%d click", many: "%d clicks")
        let opened = Step(id: "c1", name: "browser_open", app: "Chrome", label: "Opening amazon.in", state: .done, summary: "Opened amazon.in",
                          count: Step.Count(one: "opened %d page", many: "opened %d pages"))
        try saveDrawn(try notch("order the phone case in my Amazon cart", working: true, confirmations: confirmations, height: 260) {
            $0.parts = [.step(Step(id: "h", name: "Agent", app: "Computer", label: "Order the phone case in the Amazon cart", inner: [
                opened, Step(id: "c2", name: "screen_click", app: "Chrome", label: "Clicking Place your order", approval: .init(pay), count: clicks),
            ]))]
        }, "4 Computer, asking before it pays")
        waiting.cancel()
        var paid = Step(id: "c4", name: "screen_click", app: "Chrome", label: "Clicking Place your order", state: .done,
                        summary: "Clicked Place your order", count: clicks)
        paid.approval = .init(pay, decision: .allowed)
        let steps = [opened,
                     Step(id: "c2", name: "screen_click", app: "Chrome", label: "Clicking Proceed to Buy", state: .done, summary: "Clicked Proceed to Buy",
                          count: clicks),
                     Step(id: "c3", name: "screen_fill", app: "Chrome", label: "Typing in UPI ID", state: .done, summary: "Typed in UPI ID",
                          count: Step.Count(one: "typed in %d place", many: "typed in %d places")),
                     paid]
        try saveDrawn(try notch("order the phone case in my Amazon cart") {
            $0.parts = [.step(Step(id: "h", name: "Agent", app: "Computer", label: "Order the phone case", state: .done, inner: steps))]
            $0.append("Ordered. It arrives Tuesday, and the receipt is in your email.")
        }, "5 Computer done")
    }

    @Test func answerSpacing() throws {
        func notch(_ question: String, _ answer: String, step: String? = nil) -> some View {
            let model = NotchModel()
            model.notchSize = CGSize(width: 180, height: 32)
            model.lookUpFile = { $0.hasPrefix("~/Downloads/") ? .missing(URL(filePath: $0).lastPathComponent) : .notAFile }
            var exchange = Exchange(question: question)
            exchange.append(answer)
            exchange.running(step)
            exchange.status = step == nil ? .done : .working
            model.exchanges = [exchange]
            model.mode = .conversation
            return NotchView(model: model, confirmations: Confirmations()) { _ in }
                .frame(width: 540, height: 420)
                .background(Color(white: 0.85))
        }
        let hampi = "In Chrome, search Wikipedia for Hampi and tell me which empire built it."
        let first = "The search box had leftover text in it, so I cleared it. I'm typing \"Hampi\" and submitting."
        let last = "The **Vijayanagara Empire** built Hampi. It was the empire's capital from 1336 to 1565."
        let cases: [(name: String, question: String, answer: String, step: String?)] = [
            ("01 ten tool steps between two paragraphs", hampi, first + "\n\n" + last, nil),
            ("02 tools first then text", hampi, last, nil),
            ("03 text then only tools, still working", hampi, "Looking at Wikipedia now.", "Clicking Search"),
            ("04 three paragraphs", hampi, "I opened Wikipedia.\n\nI searched for Hampi.\n\n" + last, nil),
            ("05 Claude's own empty line before a tool", hampi, "Let me look.\n\n" + last, nil),
            ("06 a paragraph arriving in pieces", hampi, first + "\n\nHampi was built by the Vijayanagara Empire.", nil),
            ("07 thinking with no words", hampi, "I'm checking the page.\n\n" + last, nil),
            ("08 a follow-up question starts fresh", "And Badami?", "Badami was the capital of the **Chalukyas** from 543 to 757.", nil),
            ("09 messy - rows of empty lines", hampi, first + String(repeating: "\n", count: 20) + last, nil),
            ("10 messy - spaces on empty lines", hampi, first + "\n  \n \n\n" + last, nil),
            ("11 messy - empty lines at start and end", hampi, "\n\n" + last + "\n\n\n", nil),
            ("12 working - step line under the text", hampi, first + "\n\n", "Reading Google Chrome"),
            ("13 a list", "What's left on the PMS assistant?", "Three things are left:\n\n- The **login API** details from the PMS team\n"
                + "- The iframe domain\n- What shore staff can see, which decides how each user is limited to their ships and screens", nil),
            ("14 a numbered list", "How do I add my PAN on AWS?", "1. Open the Billing console.\n2. Go to **Tax settings**.\n3. Add the PAN and save.", nil),
            ("15 a draft to send", "Suggest a reply to Saurabh", "Here's one you could send:\n\n> Theek hai, main Claude pe login karke karta hu. "
                + "Dono docs upload karke prompt dunga.\n\nWant it shorter?", nil),
            ("17 a file that isn't there", "where is the msme spend plan v1.1?", "It was `~/Downloads/MSMELabh_Technology_Spend_Plan_v1.1.docx`, "
                + "but it isn't there anymore, so it was probably deleted.", nil),
            ("18 a missing file with a very long name", "where's the agreement?", "It isn't in Downloads anymore: "
                + "`~/Downloads/Rental_Agreement_Koramangala_Flat_4B_Signed_Final_Version_2026_November_Copy.pdf`.", nil),
            ("16 a command", "How do I set up a Python venv?", "From your project folder:\n\n```\npython3 -m venv .venv\nsource .venv/bin/activate\n"
                + "pip install -r requirements.txt\n```\n\nRun `deactivate` when you're done.", nil),
        ]
        for item in cases {
            try saveDrawn(notch(item.question, item.answer, step: item.step), item.name)
        }
    }

    @Test func notchHeights() throws {
        let screen = CGSize(width: 1470, height: 956)
        func notch(_ question: String, _ answer: String, typing: Bool = false) -> NotchView {
            let model = NotchModel()
            model.notchSize = CGSize(width: 180, height: 32)
            model.screenHeight = screen.height
            var exchange = Exchange(question: question)
            exchange.append(answer)
            exchange.status = .done
            model.exchanges = [exchange]
            model.mode = typing ? .typing : .conversation
            if typing { model.draft = "And can you also tell me which of these is closest to Bengaluru, and how long the drive takes?" }
            return NotchView(model: model, confirmations: Confirmations()) { _ in }
        }
        let question = "Tell me about the temples of Hampi."
        let longQuestion = "Tell me about the temples of Hampi: which are the oldest, which are the most visited, and which ones "
            + "I can see in a single day if I start early in the morning from Hospet?"
        let paragraph = "The **Virupaksha Temple** is the oldest, from the 7th century, and still in use today. "
            + "The **Vittala Temple** has the stone chariot and the musical pillars that ring when tapped. "
        let cases: [(name: String, view: NotchView)] = [
            ("short answer", notch(question, "The Virupaksha Temple is the oldest.")),
            ("medium answer", notch(question, paragraph)),
            ("long answer, scrolls", notch(question, String(repeating: paragraph + "\n\n", count: 8))),
            ("long answer and long question", notch(longQuestion, String(repeating: paragraph + "\n\n", count: 8))),
            ("everything at once, typing a follow-up", notch(longQuestion, String(repeating: paragraph + "\n\n", count: 8), typing: true)),
        ]
        for (index, item) in cases.enumerated() {
            let measured = NSHostingView(rootView: item.view.frame(width: Theme.width + 2 * Theme.padding))
            measured.frame.size = measured.fittingSize
            measured.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: .now + 1)
            let height = measured.fittingSize.height
            let share = Int((height / screen.height * 100).rounded())
            print("NOTCH \(item.name): \(Int(height)) pt, \(share)% of the screen")
            let onScreen = ZStack(alignment: .top) {
                LinearGradient(colors: [Color(red: 0.25, green: 0.3, blue: 0.45), Color(red: 0.55, green: 0.45, blue: 0.5)],
                               startPoint: .top, endPoint: .bottom)
                item.view.frame(width: Theme.width + 2 * Theme.padding)
                let limit = screen.height * Theme.tallestShare
                Rectangle().fill(.white.opacity(0.5)).frame(height: 1).offset(y: limit)
                Text("\(Int((Theme.tallestShare * 100).rounded()))% of the screen").font(.caption).foregroundStyle(.white.opacity(0.7))
                    .offset(x: 600, y: limit + 4)
            }
            .frame(width: screen.width, height: screen.height)
            try saveDrawn(onScreen, "\(index + 1) \(item.name) - \(share)% of the screen")
        }
    }

    @Test func answerFades() throws {
        let paragraph = "The **Virupaksha Temple** is the oldest, from the 7th century, and still in use today. "
            + "The **Vittala Temple** has the stone chariot and the musical pillars that ring when tapped."
        let long = String(repeating: paragraph + "\n\n", count: 8)
        let model = NotchModel()
        model.notchSize = CGSize(width: 180, height: 32)
        model.screenHeight = 956
        var exchange = Exchange(question: "Tell me about the temples of Hampi.")
        exchange.append(long)
        exchange.status = .done
        model.exchanges = [exchange]
        model.mode = .conversation
        try saveDrawn(NotchView(model: model, confirmations: Confirmations()) { _ in }.frame(width: 540, height: 300, alignment: .top)
            .background(Color(white: 0.85)), "1 the notch, opened at the end - top fades")
        func area(_ alignment: Alignment, _ edges: EdgeFade.Edges) -> some View {
            AnswerText.words(String(repeating: paragraph + " ", count: 6))
                .frame(width: 440, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 440, height: 131, alignment: alignment)
                .clipped()
                .edgeFade(edges)
                .padding(24)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.corner))
                .padding(20)
                .background(Color(white: 0.85))
        }
        try saveDrawn(area(.center, EdgeFade.Edges(top: 1, bottom: 1)), "2 scrolled to the middle - both fade")
        try saveDrawn(area(.top, EdgeFade.Edges(bottom: 1)), "3 scrolled to the top - bottom fades")
        try saveDrawn(area(.center, EdgeFade.Edges(top: 0.3, bottom: 1)), "4 a few points down - top barely fades")
        try saveDrawn(area(.top, EdgeFade.Edges()), "5 before - cut off with no fade")
    }

    private func saveDrawn(_ view: some View, _ name: String) throws {
        let host = NSHostingView(rootView: view.environment(\.colorScheme, .dark))
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: .now + 1)
        let bitmap = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: bitmap)
        let data = try #require(bitmap.representation(using: .png, properties: [:]))
        try data.write(to: folder.appending(path: name + ".png"))
    }

    @Test func window() throws {
        let file = URL(filePath: NSTemporaryDirectory()).appending(path: "Hampi itinerary.pdf")
        FileManager.default.createFile(atPath: file.path, contents: Data("%PDF-1.4".utf8))
        let now = try Date("2026-12-03T14:32:00+05:30", strategy: .iso8601)
        func chat(_ id: String, _ title: String, minutesAgo: Double) -> ChatLog.Chat {
            ChatLog.Chat(id: id, turns: [.init(id: id, question: title, asked: now.addingTimeInterval(-minutesAgo * 60), status: .done)])
        }
        func make(_ page: WindowModel.Page, conversation: Bool) -> (NotchModel, WindowModel) {
            let model = NotchModel(), window = WindowModel()
            model.lookUpFile = { $0 == "~/Downloads/Hampi itinerary.pdf" ? .found(FileRef(url: file, folder: "Downloads")) : .notAFile }
            window.page = page
            window.now = { now }
            window.name = "Manav"
            window.chats = [chat("a", "Tell me about the temples of Hampi.", minutesAgo: 2), chat("b", "Did I delete the PMS note?", minutesAgo: 70),
                            chat("c", "Suggest a reply to Saurabh", minutesAgo: 200), chat("d", "How do I add my PAN on AWS?", minutesAgo: 1500),
                            chat("e", "How do I set up a Python venv?", minutesAgo: 1600), chat("f", "Where's the MSME spend plan v1.1?", minutesAgo: 4000)]
            window.chats += (1...14).map { chat("old\($0)", "Older question number \($0) about something", minutesAgo: 5000 + Double($0) * 300) }
            window.claude = ClaudeStatus(state: .ready, version: "2.1.4")
            window.reminderDays = [
                ReminderDay(id: "2026-12-10", title: "Today", date: "Thursday, 10 December", rows: [
                    ReminderRow(id: "r1", title: "Read Shiva's Notion notes from the askluma onboarding", due: "Today, 9:00 AM", isLate: true),
                    ReminderRow(id: "r2", title: "Call Rahul about Hampi", due: "Today, 6:00 PM"),
                    ReminderRow(id: "r5", title: "Cancel the Vikramshila and Farakka train tickets", due: "Today, 9:00 AM", isDone: true),
                ]),
                ReminderDay(id: "2026-12-09", title: "Yesterday", date: "Wednesday, 9 December", rows: [
                    ReminderRow(id: "r0", title: "Send the MSME spend plan", due: "Yesterday, 5:00 PM", isLate: true),
                    ReminderRow(id: "r3", title: "Water the plants", due: "Tomorrow, 8:00 AM", isRepeating: true),
                ]),
                ReminderDay(id: "2026-12-07", title: "Monday", date: "7 December", rows: [
                    ReminderRow(id: "r4", title: "Renew the passport"),
                ]),
            ]
            window.projects = [ProjectRow(name: "Auth suite", notes: 2), ProjectRow(name: "CartBook", notes: 2), ProjectRow(name: "PMS assistant", notes: 1),
                               ProjectRow(name: "CartRoute", notes: 1), ProjectRow(name: "MFA", notes: 1), ProjectRow(name: "MSMELabh", notes: 1),
                               ProjectRow(name: "3S LLM", notes: 1), ProjectRow(name: "Payments revamp", notes: 0)]
            func day(_ daysAgo: Int) -> Date { Calendar.current.date(byAdding: .day, value: -daysAgo, to: Calendar.current.startOfDay(for: now))! }
            window.notes = [
                NoteDay(id: "2026-12-10", title: "Today", date: "Thu 10 Dec", notes: [
                    NoteRow(id: "1", time: "1:14 PM", text: "Central sign-in for all our apps: Keycloak is the main option. Still open: how the apps share user data.",
                            project: "Auth suite", isLearned: true),
                    NoteRow(id: "2", time: "12:40 PM", text: "Keycloak vs Auth0: pricing and self-hosting compared", project: "Auth suite",
                            link: URL(string: "https://auth0.com/blog/keycloak-vs-auth0")),
                ]),
                NoteDay(id: "2026-12-09", title: "Yesterday", date: "Wed 9 Dec", notes: [
                    NoteRow(id: "3", time: "4:40 PM", text: "Plan the PMS auth layer from the docs and the codebase, then discuss it with Pans",
                            project: "PMS assistant", reminder: "R-1", isLearned: true),
                    NoteRow(id: "4", time: "4:36 PM", text: "$5 one-time plan is done, the sidebar shows the user's cards, and the two-email flow is on Prod.",
                            project: "CartBook"),
                    NoteRow(id: "5", time: "4:30 PM", text: "Added OneSignal push notifications. The migration is done on Stage and Prod.", project: "CartRoute"),
                    NoteRow(id: "6", time: "2:10 PM", text: "Candidate onboarding link now lasts 365 days instead of 1 hour.", project: "MFA"),
                ]),
                NoteDay(id: "2026-12-07", title: "Monday", date: "7 Dec", notes: [
                    NoteRow(id: "7", time: "7:05 PM", text: "Push the $5 plan UI and the two-email flow to Prod", project: "CartBook", reminder: "R-2"),
                    NoteRow(id: "8", time: "11:20 AM", text: "Technology spend plan v3.0 from the finance team", project: "MSMELabh",
                            file: "MSMELabh Technology Spend Plan v3.0.pdf"),
                    NoteRow(id: "9", time: "9:00 AM", text: "Reviewed what Shiva did on the 3S model", project: "3S LLM"),
                ]),
                NoteDay(id: "2026-12-03", title: "Thursday", date: "3 Dec", notes: [
                    NoteRow(id: "10", time: "11:59 PM", text: "Trip on 18–19 Dec: take the MLDT and Ganga Sutlej trains, and cancel the Vikramshila and Farakka tickets by 13 Dec.",
                            reminder: "R-3"),
                ]),
            ]
            window.aboutYou = ["The user is Manav Gupta; call them Manav.", "They speak Hindi and English, often mixed.",
                               "Works at 3S on Case and the PMS assistant.", "Devansh is a close friend; Saurabh is a colleague at 3S.",
                               "Chats on WhatsApp, emails in Gmail, plans in Google Calendar."]
            if conversation {
                var first = Exchange(question: "Tell me about the temples of Hampi.")
                first.append("The **Virupaksha Temple** is the oldest, from the 7th century, and still in use today. The **Vittala Temple** has the "
                    + "stone chariot and the musical pillars that ring when tapped.")
                first.status = .done
                var second = Exchange(question: "Where's the itinerary Rahul sent?")
                second.append("It's the PDF he sent on Tuesday: `~/Downloads/Hampi itinerary.pdf`")
                second.status = .done
                model.exchanges = [first, second]
                window.currentChatID = "a"
            }
            return (model, window)
        }
        let pages: [(String, WindowModel.Page, Bool)] = [("1 chat", .chat, true), ("2 new chat", .chat, false), ("3 notes", .notes, false), ("5 reminders", .reminders, false),
                                                        ("4 about you", .memory, false)]
        for (name, page, conversation) in pages {
            let (model, window) = make(page, conversation: conversation)
            try saveDrawn(CaseWindowView(model: model, window: window).frame(width: 1180, height: 760)
                .clipShape(RoundedRectangle(cornerRadius: 12)).padding(30).background(Color(white: 0.16)), "window " + name)
        }
        let written = ["Is the CartRoute migration due?", "When is the Pirpainti train trip?", "Which trains must I cancel by 13 Dec?"]
        let built = ["When is the Airtel bill due?", "How much did I spend at Swiggy?", "What's in Rent agreement?"]
        for (name, ideas, width) in [("2b questions from Claude", written, 1180.0), ("2c questions from Claude, narrow", written, 900),
                                     ("2d questions built", built, 1180)] {
            let (model, window) = make(.chat, conversation: false)
            window.ideas = ideas
            try saveDrawn(CaseWindowView(model: model, window: window).frame(width: width, height: 760)
                .clipShape(RoundedRectangle(cornerRadius: 12)).padding(30).background(Color(white: 0.16)), "window " + name)
        }
        func memory(_ name: String, _ setup: (WindowModel) -> Void) throws {
            let (model, window) = make(.memory, conversation: false)
            window.people = [
                PersonRow(id: "devansh", name: "Devansh", note: "Close friend from college. Works with you on MSME Labh."),
                PersonRow(id: "priya sharma", name: "Priya Sharma",
                          note: "Sister. Lives in Bengaluru. You text her on WhatsApp in Hinglish, short. Number: +91 98450 12345."),
                PersonRow(id: "saurabh", name: "Saurabh", note: "Colleague at 3S. Leads the PMS assistant."),
                PersonRow(id: "dr mehta", name: "Dr. Mehta", note: "Dentist in Koramangala."),
            ]
            window.apps = [
                AppRow(id: "messages", name: "Messages",
                       note: "Texts in Hinglish: short, no full stops. Sends Priya voice notes, not long texts. Never sends anything after 11 PM without asking first."),
                AppRow(id: "contacts", name: "Contacts", note: "Papa is saved as “Papa Ji”. Use Saurabh's work number, not his personal one."),
                AppRow(id: "reminders", name: "Reminders", note: "“Evening” means 7 PM and “morning” means 9 AM. Work reminders go in the 3S list."),
                AppRow(id: "chrome", name: "Chrome",
                       note: "Profiles: main and personal for you, Delton for random things, keogramlabs and 3ssmartship for work. digitaldome isn't used."),
            ]
            setup(window)
            try saveDrawn(CaseWindowView(model: model, window: window).frame(width: 1180, height: 760)
                .clipShape(RoundedRectangle(cornerRadius: 12)).padding(30).background(Color(white: 0.16)), "window " + name)
        }
        try memory("4b memory, you") { _ in }
        try memory("4c memory, people") { $0.memoryTab = .people }
        try memory("4d memory, a person open") { window in
            window.memoryTab = .people
            window.openPerson = "priya sharma"
        }
        try memory("4d2 memory, a person forgotten") { window in
            window.memoryTab = .people
            window.forget("dr mehta")
        }
        try memory("4e memory, apps") { $0.memoryTab = .apps }
        try memory("4f memory, an app open") { window in
            window.memoryTab = .apps
            window.openApp = "messages"
        }
        do {
            let (model, window) = make(.notes, conversation: false)
            window.notesProject = "CartBook"
            try saveDrawn(CaseWindowView(model: model, window: window).frame(width: 1180, height: 760)
                .clipShape(RoundedRectangle(cornerRadius: 12)).padding(30).background(Color(white: 0.16)), "window 3b notes, one project")
            window.notesProject = "3S LLM"
            try saveDrawn(CaseWindowView(model: model, window: window).frame(width: 1180, height: 760)
                .clipShape(RoundedRectangle(cornerRadius: 12)).padding(30).background(Color(white: 0.16)), "window 3c notes, a project under More")
            window.page = .reminders
            window.focusedReminder = "r2"
            try saveDrawn(CaseWindowView(model: model, window: window).frame(width: 1180, height: 760)
                .clipShape(RoundedRectangle(cornerRadius: 12)).padding(30).background(Color(white: 0.16)), "window 5b reminders, one opened from a note")
        }
        do {
            let (model, window) = make(.chat, conversation: true)
            model.exchanges[0].used = [.init(kind: .person, title: "Rahul", text: "Friend; planned the Hampi trip"),
                                       .init(kind: .note, title: "3 Dec", text: "Hampi itinerary from Rahul: 3 days, Virupaksha first")]
            try saveDrawn(CaseWindowView(model: model, window: window).frame(width: 1180, height: 760)
                .clipShape(RoundedRectangle(cornerRadius: 12)).padding(30).background(Color(white: 0.16)), "window 1b chat, what was used")
        }
    }

    @Test func projectsAndRemindersDesigns() throws {
        func page(_ setup: (WindowModel) -> Void, renaming: String? = nil, draft: String? = nil) -> some View {
            let window = WindowModel()
            window.page = .notes
            window.projects = [ProjectRow(name: "Luma Manning (MFA)", notes: 6), ProjectRow(name: "PMS assistant", notes: 15),
                               ProjectRow(name: "CartRoute", notes: 19), ProjectRow(name: "askluma", notes: 2), ProjectRow(name: "MFA", notes: 2),
                               ProjectRow(name: "CartBook", notes: 14), ProjectRow(name: "Payments revamp", notes: 0)]
            window.notes = [
                NoteDay(id: "2026-12-11", title: "Today", date: "Friday, 11 December", notes: [
                    NoteRow(id: "1", time: "2:40 PM", text: "Add the organization logo to the API for the login screen; Vipul is waiting on it for the sign-in PR.",
                            project: "Luma Manning (MFA)", reminder: "R-1"),
                    NoteRow(id: "2", time: "2:37 PM", text: "Review and merge Vipul's org/admin PR.", project: "Luma Manning (MFA)", reminder: "R-2"),
                    NoteRow(id: "3", time: "11:13 AM", text: "Fixed a bug in the askluma front end and pushed it to Dev.", project: "askluma"),
                ]),
                NoteDay(id: "2026-12-10", title: "Yesterday", date: "Thursday, 10 December", notes: [
                    NoteRow(id: "4", time: "1:14 PM", text: "Central sign-in: Keycloak is the main option. Still open: sharing data across apps.", project: "MFA"),
                ]),
            ]
            setup(window)
            return NotesPage(window: window, renaming: renaming, draft: draft).frame(width: 900, height: 560).background(Theme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 12)).padding(30).background(Color(white: 0.16))
        }
        try saveDrawn(page { _ in }, "1 all notes, projects as chips")
        try saveDrawn(page { $0.notesProject = "Luma Manning (MFA)" }, "2 a project picked")
        try saveDrawn(page({ $0.notesProject = "MFA" }, renaming: "MFA"), "3 double-clicked a chip to rename it")
        try saveDrawn(page({ $0.notesProject = "MFA" }, renaming: "MFA", draft: "Luma Manning (mfa)"), "3b renaming to a name that's taken merges")
        try saveDrawn(page { $0.deleteProject("askluma") }, "4 a project deleted, with Undo")
        try saveDrawn(page { $0.notesProject = "Payments revamp" }, "5 a project with no notes yet")
        try saveDrawn(page { window in
            window.projects += ["CartBook v2", "MSMELabh", "3S LLM", "Home", "Goa 2027 trip", "MakeAgent community", "PMS auth"].map { ProjectRow(name: $0, notes: 1) }
        }, "6 many projects wrap")

        func reminders(_ days: [ReminderDay]) -> some View {
            let window = WindowModel()
            window.page = .reminders
            window.reminderDays = days
            return RemindersPage(window: window).frame(width: 900, height: 640).background(Theme.surface)
                .clipShape(RoundedRectangle(cornerRadius: 12)).padding(30).background(Color(white: 0.16))
        }
        try saveDrawn(reminders([
            ReminderDay(id: "2026-12-11", title: "Today", date: "Friday, 11 December", rows: [
                ReminderRow(id: "a", title: "Add org logo to API for login screen", due: "Today, 5:00 PM"),
                ReminderRow(id: "b", title: "Review and merge Vipul's org/admin PR"),
                ReminderRow(id: "c", title: "Ask Deepansh if askluma Dev can go to Prod", isDone: true),
            ]),
            ReminderDay(id: "2026-12-10", title: "Yesterday", date: "Thursday, 10 December", rows: [
                ReminderRow(id: "d", title: "Cancel Vikramshila + Farakka on IRCTC", due: "Sun 13 Dec, 9:00 AM"),
            ]),
            ReminderDay(id: "2026-12-07", title: "Monday", date: "7 December", rows: [
                ReminderRow(id: "e", title: "Send the MSME spend plan", due: "Yesterday, 5:00 PM", isLate: true),
                ReminderRow(id: "f", title: "Water the plants", due: "Tomorrow, 8:00 AM", isRepeating: true),
            ]),
            ReminderDay(id: "2026-11-27", title: "Friday, 27 November", date: "Friday, 27 November", rows: [
                ReminderRow(id: "g", title: "Renew the passport"),
            ]),
            ReminderDay(id: "earlier", title: "Earlier", date: "Earlier", rows: [ReminderRow(id: "h", title: "Pay the electricity bill")]),
        ]), "7 reminders by the day they were made")
    }

    @Test func connectAppsDesigns() throws {
        let builtIn = [
            BuiltInAppRow(id: "messages", name: "Messages", use: "Reads and sends your iMessages and texts", isAllowed: true),
            BuiltInAppRow(id: "contacts", name: "Contacts", use: "Finds people's numbers and emails", isAllowed: true),
            BuiltInAppRow(id: "reminders", name: "Reminders", use: "Adds, lists and finishes your reminders", isAllowed: true),
            BuiltInAppRow(id: "chrome", name: "Chrome", use: "Lists, shows and closes your tabs", isAllowed: true),
        ]
        func window(width: CGFloat = 1180, _ setup: (WindowModel) -> Void) -> some View {
            let model = NotchModel(), window = WindowModel()
            window.page = .connect
            window.claude = ClaudeStatus(state: .ready, version: "2.1.4")
            window.builtInApps = builtIn
            setup(window)
            return CaseWindowView(model: model, window: window).frame(width: width, height: 760)
                .clipShape(RoundedRectangle(cornerRadius: 12)).padding(30).background(Color(white: 0.16))
        }
        let code = "2@Pz8xQ2tIbAJkZXZpY2UtbGlua2luZy1jb2RlLWZvci1jYXNl,ZmFrZS1ub2lzZS1rZXk=,c2VjcmV0LWlkZW50aXR5LWtleQ==,YWR2LXNlY3JldA=="
        try saveDrawn(window { _ in }, "1 not connected")
        try saveDrawn(window { $0.builtInApps[3].isAllowed = false; $0.builtInApps[0].isAllowed = false }, "2 two apps need allowing")
        try saveDrawn(window { $0.whatsApp = .linking(code: nil) }, "3 getting a code")
        try saveDrawn(window { $0.whatsApp = .linking(code: code) }, "4 scan the code")
        try saveDrawn(window { $0.whatsApp = .failed("The code ran out before it was scanned.") }, "5 linking failed")
        try saveDrawn(window { $0.whatsApp = .connected(number: "+91 98450 12345") }, "6 connected")
        try saveDrawn(window(width: 860) { $0.whatsApp = .connected(number: "+1 (415) 555-0132") }, "7 connected, smallest window")
        try saveDrawn(window(width: 860) { $0.whatsApp = .linking(code: code) }, "8 scan the code, smallest window")
        try saveDrawn(window { $0.builtInApps = [] }, "9 before the apps are checked")
    }

    @Test func messageCardDesigns() throws {
        func card(_ message: IncomingMessage) -> some View {
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: 32)
                MessageCard(message: message)
                    .padding([.horizontal, .bottom], Theme.padding)
                    .padding(.top, Theme.contentTop)
            }
            .frame(width: Theme.width)
            .background(Theme.surface, in: UnevenRoundedRectangle(bottomLeadingRadius: Theme.corner, bottomTrailingRadius: Theme.corner))
            .frame(width: 680, alignment: .top)
            .padding(.bottom, 40)
            .background(Color(white: 0.85))
        }
        let mom = IncomingMessage(id: "1", app: "WhatsApp", sender: "Mom", text: "Reached? When will you be home", time: "now")
        try save(card(mom), "1 a message")
        var group = mom
        group.sender = "Rahul Verma"
        group.group = "Hampi trip"
        group.text = "@Manav can you book the hotel tonight? Prices go up tomorrow"
        try save(card(group), "2 mentioned in a group")
        var long = mom
        long.text = "Okay so for Saturday: the train is at 6:40 from Yeshwantpur, so leave home by 5:45. Rahul is bringing the tent and "
            + "the stove, Priya has the snacks, and I'll pack dinner for everyone. Carry a jacket, it gets cold at night. Also please "
            + "book the cab for Sunday evening, the last bus back is at 7 and we'll miss it if the trek runs late. Call me tonight?"
        try save(card(long), "3 a long message")
        var more = mom
        more.waiting = 2
        more.time = "12 min"
        try save(card(more), "4 more messages waiting")
        var photo = mom
        photo.text = "Photo · Look at this view!"
        try save(card(photo), "5 a photo")
        var longName = mom
        longName.sender = "Dr. Venkataraghavan Subramaniam (Clinic)"
        longName.group = "Apartment 4B residents and maintenance"
        try save(card(longName), "6 long names")
        let model = NotchModel()
        model.isMessageCardHidden = true
        try save(NotchView(model: model, confirmations: Confirmations()) { _ in }.frame(width: 680, height: 90).background(Color(white: 0.85)),
                 "7 hidden behind the dot")
    }

    @Test func vocabularyDesigns() throws {
        func window(_ setup: (WindowModel) -> Void) -> some View {
            let model = NotchModel(), window = WindowModel()
            window.name = "Manav"
            window.claude = ClaudeStatus(state: .ready, version: "2.1.4")
            window.aboutYou = ["Manav, a lead engineer in Bengaluru", "Works on CartRoute with Deepans"]
            setup(window)
            return CaseWindowView(model: model, window: window).frame(width: 1180, height: 760)
                .clipShape(RoundedRectangle(cornerRadius: 12)).padding(30).background(Color(white: 0.16))
        }
        let words = [
            VocabularyEntry(term: "Deepans", soundsLike: ["Devans"]),
            VocabularyEntry(term: "Parakeet", soundsLike: ["Prakit", "Prakish"]),
            VocabularyEntry(term: "CartRoute", soundsLike: ["cart root", "card route"]),
            VocabularyEntry(term: "Pirpainti"),
            VocabularyEntry(term: "Hampi"),
        ]
        try saveDrawn(window { window in
            window.page = .memory
            window.vocabulary = words
        }, "vocabulary 1 about you with its button")
        try saveDrawn(window { window in
            window.page = .memory
            window.showsVocabulary = true
            window.vocabulary = words
        }, "vocabulary 2 page")
        try saveDrawn(window { window in
            window.page = .memory
            window.showsVocabulary = true
        }, "vocabulary 3 empty")
        try saveDrawn(window { window in
            window.page = .memory
            window.showsVocabulary = true
            window.vocabulary = words + (1...130).map { VocabularyEntry(term: "Word\($0)") }
        }, "vocabulary 4 long list")
        try saveDrawn(window { window in
            window.page = .chat
            window.speechModelDownload = SpeechModelDownload(received: 307_000_000, total: 731_357_568)
        }, "vocabulary 5 speech model downloading")
        try saveDrawn(window { window in
            window.page = .chat
            window.speechModelDownload = SpeechModelDownload(received: 307_000_000, total: 731_357_568, failed: true)
        }, "vocabulary 6 speech model didn't download")
    }

    @Test func speechModelLineKeepsItsHeight() {
        func height(_ download: SpeechModelDownload) -> CGFloat {
            let host = NSHostingView(rootView: SpeechModelLine(download: download, onRetry: {}).frame(width: 240))
            return host.fittingSize.height
        }
        let downloading = height(SpeechModelDownload(received: 1, total: 2))
        let failed = height(SpeechModelDownload(received: 1, total: 2, failed: true))
        #expect(downloading == failed)
    }

    @Test func meetingDesigns() throws {
        let notchSize = CGSize(width: 180, height: 32)
        func backdrop(_ view: some View) -> some View {
            view.frame(width: 820, height: 330, alignment: .top).background(Color(white: 0.85))
        }
        func notch(pointing: Bool = false, _ setup: (NotchModel) -> Void) -> some View {
            let model = NotchModel()
            model.notchSize = notchSize
            setup(model)
            return backdrop(NotchView(model: model, confirmations: Confirmations(), pointing: pointing) { _ in })
        }
        func opened(width: CGFloat = Theme.width, _ content: some View) -> some View {
            backdrop(VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: notchSize.height)
                content
                    .padding([.horizontal, .bottom], Theme.padding)
                    .padding(.top, Theme.contentTop)
                    .frame(width: width, alignment: .leading)
            }
            .frame(width: width)
            .background(Theme.surface, in: UnevenRoundedRectangle(bottomLeadingRadius: Theme.corner, bottomTrailingRadius: Theme.corner)))
        }
        let offer = MeetingOffer(app: "Google Meet")
        try save(notch { $0.offer = offer }, "1 offer, beside the notch")
        try save(notch { model in
            model.offer = offer
            var exchange = Exchange(question: "What's on my calendar today?")
            exchange.append("Just the **PMS login API sync** at 2:00 PM.")
            exchange.status = .done
            model.exchanges = [exchange]
            model.mode = .conversation
        }, "1b offer, during a chat")
        try save(notch { $0.recording = .sample }, "2 recording")
        try save(notch(pointing: true) { $0.recording = .sample }, "3 recording, pointed at")
        let paused = Recording(name: "Google Meet", started: .now - 724, pausedFor: 60, pausedAt: .now - 30)
        try save(notch { $0.recording = paused }, "4 paused")
        try save(notch(pointing: true) { $0.recording = paused }, "5 paused, pointed at")
        try save(notch { model in
            model.recording = .sample
            var exchange = Exchange(question: "What did Saurabh say about the login API?")
            exchange.append("He said the PMS team will send the login API details by **Friday**.")
            exchange.status = .done
            model.exchanges = [exchange]
            model.mode = .conversation
        }, "6 recording, during a chat")
        try save(notch { model in
            model.recording = .sample
            model.mode = .hint("Case hasn't heard the other side yet. If people are talking, allow Case in System Settings → Privacy & Security.")
        }, "7 can't hear the other side")
        try save(opened(MeetingWritingView(minutes: 24)), "8 writing notes")
        try save(opened(MeetingDoneView(done: .sample)), "9 notes ready")
        try save(notch(pointing: true) { $0.recording = Recording(name: "Meeting", started: .now - 1810, level: 0.5) }, "10 meeting in a room, pointed at")

        let now = try Date("2026-12-04T16:10:00+05:30", strategy: .iso8601)
        func at(_ daysAgo: Int, _ hour: Int, _ minute: Int = 0) -> Date {
            let day = Calendar.current.date(byAdding: .day, value: -daysAgo, to: Calendar.current.startOfDay(for: now))!
            return Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
        }
        let sync = MeetingRow(
            id: "m1", title: "PMS login API sync", app: "Google Meet", start: at(0, 14), time: "2:00 PM", duration: "24 min",
            people: ["Saurabh", "Priya", "Devansh"],
            summary: "The PMS team sends the login API details by Friday. You'll replace the Supabase login next week, once the keys "
                + "are in, and Priya checks the cart route migration before Monday.",
            sections: [
                .init("Login API", ["The PMS team sends the API details and keys by Friday.",
                                    "Saurabh wants a working demo of the new login by next Wednesday.",
                                    "Sessions stay on Supabase for now; only sign-in moves."]),
                .init("Cart route migration", ["Priya found two routes still on the old schema.",
                                               "It has to be done before Monday's release, or the release waits."]),
                .init("Decided", ["No new login screens; the PMS API slots into the current flow.",
                                  "Devansh owns the release checklist."]),
            ],
            actions: [.init("Replace the Supabase login with the PMS API", when: "Next week"),
                      .init("Send Saurabh the demo link", when: "Wednesday", isReminded: true),
                      .init("Check the cart route migration", owner: "Priya", when: "Before Monday")],
            transcript: [.init("Saurabh", "0:04", "Okay, let's start with the login API for PMS."),
                         .init("You", "0:11", "Do we have the API details yet?", isYou: true),
                         .init("Saurabh", "0:15", "Not yet. The PMS team will send the details by Friday."),
                         .init("You", "0:24", "Then I'll replace the Supabase login next week.", isYou: true),
                         .init("Priya", "0:31", "Please also check the cart route migration before Monday. Two routes are still on the old schema."),
                         .init("Devansh", "0:45", "I'll keep the release checklist."),
                         .init("Saurabh", "0:52", "And I'd like a demo of the new login by next Wednesday.")])
        let meetings = [
            MeetingRow(id: "m0", title: "Google Meet call", app: "Google Meet", start: at(0, 16), time: "4:00 PM", duration: "12:04", state: .recording),
            sync,
            MeetingRow(id: "m2", title: "Standup", app: "Zoom", start: at(0, 10), time: "10:00 AM", duration: "15 min",
                       people: ["Saurabh", "Priya", "Devansh", "Rahul"], summary: "", actions: [.init("Fix the Safari login bug")]),
            MeetingRow(id: "m3", title: "Hampi trip plan", app: nil, start: at(1, 19, 30), time: "7:30 PM", duration: "41 min",
                       people: ["Rahul"], summary: "", actions: [.init("Book the Hampi train", isReminded: true)]),
            MeetingRow(id: "m4", title: "MSME spend plan review", app: "Microsoft Teams", start: at(1, 11), time: "11:00 AM", duration: "52 min",
                       people: ["Finance team"], summary: "", actions: [.init("Send the v1.2 numbers"), .init("Ask for the GST split")]),
            MeetingRow(id: "m5", title: "askluma onboarding", app: "Google Meet", start: at(3, 15), time: "3:00 PM", duration: "1 hr 5 min",
                       people: ["Shiva", "Anjali"], summary: ""),
            MeetingRow(id: "m6", title: "Interview: backend role", app: "Zoom", start: at(9, 12), time: "12:00 PM", duration: "45 min",
                       people: ["Karthik"], summary: ""),
        ]
        func page(_ name: String, width: CGFloat = 1180, height: CGFloat = 760, _ setup: (WindowModel) -> Void) throws {
            let model = NotchModel(), window = WindowModel()
            window.page = .meetings
            window.now = { now }
            window.claude = ClaudeStatus(state: .ready, version: "2.1.4")
            window.chats = [("a", "What did Saurabh say about the login API?", 20.0), ("b", "Did I delete the PMS note?", 90),
                            ("c", "Suggest a reply to Saurabh", 300)].map { id, title, ago in
                ChatLog.Chat(id: id, turns: [.init(id: id, question: title, asked: now.addingTimeInterval(-ago * 60), status: .done)])
            }
            window.meetings = meetings
            setup(window)
            try saveDrawn(CaseWindowView(model: model, window: window).frame(width: width, height: height)
                .clipShape(RoundedRectangle(cornerRadius: 12)).padding(30).background(Color(white: 0.16)), name)
        }
        try page("W3b transcript, a window 1010 wide", width: 1010) { window in
            window.openMeeting = "m1"
            window.showsTranscript = true
        }
        try page("W3c transcript, the narrowest window", width: 860) { window in
            window.openMeeting = "m1"
            window.showsTranscript = true
        }
        try page("W8 a fix made", width: 1010) { window in
            window.openMeeting = "m1"
            window.meetingChangeID = "m1"
            window.meetingChange = .changed("Changed Cardbook to Cartbook in 3 places.")
            window.meetingUpdated = ["The PMS team sends the API details and keys by Friday.", "Priya found two routes still on the old schema."]
        }
        try page("W8b a fix made, all of it", width: 1010, height: 1300) { window in
            window.openMeeting = "m1"
            window.meetingChangeID = "m1"
            window.meetingChange = .changed("Kept the 2 most important action items.")
            window.meetingUpdated = ["Replace the Supabase login with the PMS API"]
        }
        try page("W11 notes still being written", width: 1010) { $0.openMeeting = "m0" }
        try page("W9 a question answered", width: 1010) { window in
            window.openMeeting = "m1"
            window.meetingChangeID = "m1"
            window.meetingChange = .answered("Saurabh said the PMS team sends the login API details by Friday, and you replace the Supabase login after.")
        }
        try page("W10 updating", width: 1010) { window in
            window.openMeeting = "m1"
            window.meetingDraft = "it's Cartbook, not Cardbook"
            window.meetingChangeID = "m1"
            window.meetingChange = .working
        }
        try page("W2b a meeting open, all of it", height: 1240) { $0.openMeeting = "m1" }
        try page("W1 meetings") { _ in }
        try page("W2 a meeting open") { $0.openMeeting = "m1" }
        try page("W3 a meeting open, with its transcript") { window in
            window.openMeeting = "m1"
            window.showsTranscript = true
        }
        try page("W4 the meeting being recorded") { $0.openMeeting = "m0" }
        try page("W5 no meetings yet") { $0.meetings = [] }
        try page("W7 notes that couldn't be written") { window in
            window.meetings = [MeetingRow(id: "f", title: "Zoom call", app: "Zoom", start: at(0, 11), time: "11:00 AM", duration: "18 min",
                                          state: .failed)] + meetings.dropFirst()
            window.openMeeting = "f"
        }
        if let folder = ProcessInfo.processInfo.environment["CASE_MEETING"].map({ URL(filePath: $0) }),
           let notes = try JSONSerialization.jsonObject(with: Data(contentsOf: folder.appending(path: "notes.json"))) as? [String: Any] {
            let names = notes["speakers"] as? [String: String] ?? [:]
            let lines = try String(contentsOf: folder.appending(path: "lines.jsonl"), encoding: .utf8).split(separator: "\n")
                .compactMap { try JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
            let transcript = lines.map { line in
                let side = line["side"] as? String
                let who = (line["speaker"] as? String).map { names[$0] ?? $0 } ?? (side == "you" ? "You" : "Them")
                let start = Int(line["start"] as? Double ?? 0)
                return MeetingRow.Line(who, "\(start / 60):\(String(format: "%02d", start % 60))", line["text"] as? String ?? "", isYou: side == "you")
            }
            let real = MeetingRow(
                id: "real", title: notes["title"] as? String ?? "", app: "Google Meet", start: at(0, 9, 11), time: "9:11 AM", duration: "1 min",
                people: Array(Set(names.values)).sorted(), summary: notes["summary"] as? String,
                sections: (notes["sections"] as? [[String: Any]] ?? []).map { .init($0["heading"] as? String ?? "", $0["points"] as? [String] ?? []) },
                actions: (notes["actions"] as? [[String: Any]] ?? []).map { action in
                    let owner = action["owner"] as? String
                    return .init(action["text"] as? String ?? "", owner: owner == "You" ? nil : owner, when: action["when"] as? String)
                },
                transcript: transcript)
            try page("W6 a real meeting", height: 1300) { window in
                window.meetings = [real] + meetings.dropFirst()
                window.openMeeting = "real"
                window.showsTranscript = true
            }
        }
    }

    @Test func windowEdges() throws {
        let now = try Date("2026-12-03T14:32:00+05:30", strategy: .iso8601)
        func draw(_ name: String, _ setup: (NotchModel, WindowModel) -> Void) throws {
            let model = NotchModel(), window = WindowModel()
            window.now = { now }
            setup(model, window)
            try saveDrawn(CaseWindowView(model: model, window: window).frame(width: 1180, height: 760)
                .clipShape(RoundedRectangle(cornerRadius: 12)).padding(30).background(Color(white: 0.16)), "edge " + name)
        }
        let long = "Can you look through every bill and invoice I've saved since September and tell me which ones are still unpaid, how much I owe in total, and which is due first?"
        try draw("1 empty, signed out") { _, window in
            window.claude = ClaudeStatus(state: .signedOut)
        }
        try draw("2 empty notes") { _, window in window.page = .notes }
        try draw("3 empty reminders") { _, window in window.page = .reminders }
        try draw("4 empty about you") { _, window in window.page = .memory }
        try draw("5 answering, long text, failed and stopped") { model, window in
            window.claude = ClaudeStatus(state: .ready, version: "2.1.4")
            window.chats = [ChatLog.Chat(id: "a", turns: [.init(id: "a", question: long, asked: now, status: .done)])]
            window.currentChatID = "a"
            var failed = Exchange(question: "What's on my calendar?")
            failed.status = .failed("Claude Code couldn't be reached. Check your internet connection.")
            var stopped = Exchange(question: "Write me a long essay about Hampi")
            stopped.append("Hampi was the capital of the Vijayanagara Empire")
            stopped.status = .stopped
            var working = Exchange(question: long)
            working.running("Searching your notes")
            model.exchanges = [failed, stopped, working]
        }
        try draw("6 long reminders") { _, window in
            window.page = .reminders
            window.reminderDays = [ReminderDay(id: "d", title: "Today", date: "Thursday, 10 December", rows: [
                ReminderRow(id: "r", title: String(repeating: "Read Shiva's Notion notes from the askluma onboarding ", count: 3),
                            due: "Wed 31 Dec 2027, 11:59 PM", isLate: false, isRepeating: true)])]
        }
        try draw("8 about you, as onboarding saved it") { _, window in
            window.page = .memory
            window.aboutYou = ["Name: Manav Gupta, goes by Manav", "Work: software engineer, lead engineer (prefers not to share company name)",
                               "Projects: askluma, cartbook, and several others",
                               "People: papa (their dad), Nayansi (their sister), Devansh (friend), Saurabh (friend)",
                               "Chats on WhatsApp; has a group with friends planning a Goa 2027 trip (group name changes)",
                               "Email: Gmail", "Calendar: Google Calendar", "Languages: English and Hindi, often mixed"]
        }
        let saved = ["Name: Manav Gupta, goes by Manav", "Work: software engineer, lead engineer (prefers not to share company name)",
                     "Projects: askluma, cartbook, and several others",
                     "People: papa (their dad), Nayansi (their sister), Devansh (friend), Saurabh (colleague)",
                     "Chats on WhatsApp; has a group with friends planning a Goa 2027 trip (group name changes)",
                     "Email: Gmail", "Calendar: Google Calendar", "Languages: English and Hindi, often mixed", "Lives in Bengaluru"]
        try draw("9 about you, updating") { _, window in
            window.page = .memory
            window.aboutYou = saved
            window.memoryDraft = "Saurabh is a colleague, not a friend. And I live in Bengaluru"
            window.memoryState = .working
        }
        try draw("10 about you, just updated") { _, window in
            window.page = .memory
            window.aboutYou = saved
            window.memoryState = .updated
        }
        try draw("11 about you, failed") { _, window in
            window.page = .memory
            window.aboutYou = saved
            window.memoryDraft = "I moved to Pune"
            window.memoryState = .failed("Claude Code isn't signed in, so nothing was changed.")
        }
        try draw("7 onboarding") { model, window in
            window.claude = ClaudeStatus(state: .settingUp)
            model.isOnboarding = true
        }
    }

    @Test func screenshotNotices() throws {
        let page = VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) { ForEach(0 ..< 3) { _ in Circle().fill(Color(white: 0.8)).frame(width: 10) } }
            Text("Build failed").font(.system(size: 24, weight: .semibold)).foregroundStyle(.black)
            Text("cannot assign value of type 'CGFloat'").font(.system(size: 14, design: .monospaced)).foregroundStyle(.gray)
            RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.9)).frame(height: 60)
        }
        .padding(24)
        .frame(width: 640, height: 400, alignment: .topLeading)
        .background(.white)
        let picture = try #require(ImageRenderer(content: page).nsImage)

        func render(_ name: String, height: CGFloat = 160, _ notice: Notice, _ setup: (NotchModel) -> Void = { _ in }) throws {
            let model = NotchModel()
            model.notchSize = CGSize(width: 180, height: 32)
            model.mode = .notice(notice)
            setup(model)
            try save(NotchView(model: model, confirmations: Confirmations()) { _ in }
                .frame(width: 680, height: height, alignment: .top).background(Color(white: 0.85)), name)
        }
        let copied = Notice(.copied, title: "copied to your clipboard", detail: "Paste it anywhere with ⌘V")
        var shown = copied
        shown.picture = picture
        try render("1 words only", copied)
        try render("2 with a small picture", shown)
        try render("3 taken straight to the clipboard", Notice(.copied, title: "on your clipboard", detail: "Paste it anywhere with ⌘V",
                                                                picture: picture))
        try render("5 during a meeting", height: 240, shown) { $0.recording = .sample }
        try render("6 a recording", Notice(.recorded, title: "saved", detail: "0:12 · On your Desktop", picture: picture))
        func screen(_ width: CGFloat, _ height: CGFloat) throws -> NSImage {
            try #require(ImageRenderer(content: VStack(alignment: .leading, spacing: 10) {
                Text("Build failed").font(.system(size: 24, weight: .semibold)).foregroundStyle(.black)
                RoundedRectangle(cornerRadius: 6).fill(Color(white: 0.9)).frame(height: 60)
            }.padding(24).frame(width: width, height: height, alignment: .topLeading).background(.white)).nsImage)
        }
        let tall = try screen(300, 600)
        let wide = try screen(1600, 300)
        try render("7 a tall screenshot, whole", Notice(.copied, title: "copied to your clipboard", detail: "Paste it anywhere with ⌘V",
                                                         picture: tall))
        try render("8 a very wide screenshot, whole", Notice(.copied, title: "copied to your clipboard", detail: "Paste it anywhere with ⌘V",
                                                              picture: wide))
    }
}

