import AppKit
import CaseCore
@testable import NotchUI
import SwiftUI
import Testing

/// Draws the mark and notch views to PNGs for a visual check. Run with CASE_RENDER=<folder>.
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
        // On a white page and a dark one, where it has to show up on both.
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
        func notch(_ setup: (NotchModel, Confirmations) -> Void) -> some View {
            let model = NotchModel(), confirmations = Confirmations()
            model.notchSize = CGSize(width: 180, height: 32)
            setup(model, confirmations)
            return NotchView(model: model, confirmations: confirmations) { _ in }
                .frame(width: 540, height: 300)
                .background(Color(white: 0.85))
        }
        try save(notch { model, _ in model.mode = .resting }, "resting")
        try save(notch { model, _ in
            var exchange = Exchange(question: "What's the weather in Delhi?")
            exchange.step = "Searching the web"
            exchange.answer = "It's **24°C** and clear in Delhi right now, from weather.com."
            exchange.status = .working
            model.exchanges = [exchange]
            model.mode = .conversation
        }, "working")
        try save(notch { model, _ in
            var exchange = Exchange(question: "What's the weather in Delhi?")
            exchange.answer = "It's **24°C** and clear in Delhi right now, from weather.com."
            exchange.status = .done
            model.exchanges = [exchange]
            model.mode = .conversation
        }, "done")
        try save(notch { model, _ in model.mode = .notice(.sample) }, "notice")
        try save(notch { model, _ in model.mode = .meeting(.sample) }, "meeting")
    }

    /// Answers written around many tool steps, spaced every way Claude can space them: none should show a gap.
    /// The first eight are answers as Case's reader puts them together; the last four are messy text the notch
    /// tidies itself, in case any ever gets through.
    @Test func answerSpacing() throws {
        func notch(_ question: String, _ answer: String, step: String? = nil) -> some View {
            let model = NotchModel()
            model.notchSize = CGSize(width: 180, height: 32)
            model.lookUpFile = { $0.hasPrefix("~/Downloads/") ? .missing(URL(filePath: $0).lastPathComponent) : .notAFile }
            var exchange = Exchange(question: question)
            exchange.answer = answer
            exchange.step = step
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

    /// The notch on a full-size screen like the user's, 1470 × 956, for a short answer up to the tallest it gets.
    /// Each picture's name says how much of the screen the notch takes.
    @Test func notchHeights() throws {
        let screen = CGSize(width: 1470, height: 956)
        func notch(_ question: String, _ answer: String, typing: Bool = false) -> NotchView {
            let model = NotchModel()
            model.notchSize = CGSize(width: 180, height: 32)
            model.screenHeight = screen.height
            var exchange = Exchange(question: question)
            exchange.answer = answer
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
            // Measured once the question and the line below have told the answer how much room they take.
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

    /// A long answer's fade, at each place it can be scrolled to. The notch opens at an answer's end, so only its
    /// top fades; scrolled up, the bottom fades too, and at the very top only the bottom does.
    @Test func answerFades() throws {
        let paragraph = "The **Virupaksha Temple** is the oldest, from the 7th century, and still in use today. "
            + "The **Vittala Temple** has the stone chariot and the musical pillars that ring when tapped."
        let long = String(repeating: paragraph + "\n\n", count: 8)
        let model = NotchModel()
        model.notchSize = CGSize(width: 180, height: 32)
        model.screenHeight = 956
        var exchange = Exchange(question: "Tell me about the temples of Hampi.")
        exchange.answer = long
        exchange.status = .done
        model.exchanges = [exchange]
        model.mode = .conversation
        try saveDrawn(NotchView(model: model, confirmations: Confirmations()) { _ in }.frame(width: 540, height: 300, alignment: .top)
            .background(Color(white: 0.85)), "1 the notch, opened at the end - top fades")
        // The answer area alone, as it looks scrolled to the middle and to the top.
        func area(_ alignment: Alignment, _ edges: EdgeFade.Edges) -> some View {
            // One long paragraph, so a line is cut at both edges rather than an empty line between paragraphs.
            AnswerText.words(String(repeating: paragraph + " ", count: 6))
                .frame(width: 440, alignment: .leading)
                // Its full height, overflowing and clipped like a scroll view does, not shortened with an ellipsis.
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

    /// Drawn the way a window draws it. ImageRenderer leaves what's inside a scroll view out, like the answer.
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

    /// Every notice about files from Downloads, built by a NoticeBoard the way the app does.
    @Test func notices() throws {
        let now = Date.now
        func file(_ title: String, _ label: String, _ amount: String? = nil, minutesAgo: Double = 0) -> NoticeBoard.SavedFile {
            NoticeBoard.SavedFile(file: title, title: title, label: label, amount: amount, arrived: now.addingTimeInterval(-minutesAgo * 60))
        }
        func render(_ name: String, height: CGFloat = 200, _ fill: (inout NoticeBoard) -> Void) throws {
            var board = NoticeBoard()
            fill(&board)
            _ = board.showNext(isFree: true)
            let model = NotchModel()
            model.notchSize = CGSize(width: 180, height: 32)
            if let notice = board.notice(now: now) { model.mode = .notice(notice) }
            try save(NotchView(model: model, confirmations: Confirmations()) { _ in }
                .frame(width: 540, height: height).background(Color(white: 0.85)), "notice-" + name)
        }
        try render("1-record") { $0.saved(file("IndiGo BLR → DEL, 12 Dec", "Booking", "₹6,240")) }
        try render("2-contract") { $0.saved(file("Rent agreement, ends 31 Mar 2027", "Contract", "₹25,000")) }
        try render("3-note") { $0.saved(file("Paper \"Attention Is All You Need\"", "Paper")) }
        try render("4-id") { $0.saved(file("Passport, expires 14 Mar 2031", "ID")) }
        try render("5-three-files", height: 240) { board in
            board.saved(file("Airtel bill, due 3 Dec", "Bill", "₹649"))
            board.saved(file("Swiggy order", "Receipt", "₹412"))
            board.saved(file("Paper \"Attention Is All You Need\"", "Paper"))
        }
        try render("6-many-files", height: 240) { board in
            for number in 1 ... 7 { board.saved(file("Receipt \(number)", "Receipt", "₹\(number * 100)")) }
        }
        try render("7-late") { $0.saved(file("Airtel bill, due 3 Dec", "Bill", "₹649", minutesAgo: 125)) }
        try render("8-long-title") { $0.saved(file("Paper \"A Survey of Retrieval-Augmented Generation for Large Language Models\"", "Paper")) }
        try render("9-locked") { $0.locked("HDFC statement Nov 2026.pdf") }
        try render("10-salary") { $0.saved(file("Salary, Nov 2026", "Salary", "₹85,000")) }
        try render("11-removed") { board in
            board.saved(file("Airtel bill, due 3 Dec", "Bill", "₹649"))
            _ = board.showNext(isFree: true)
            _ = board.undo()
        }
    }

    /// A reminder over everything else the notch can show.
    @Test func reminders() async throws {
        func notch(_ confirmations: Confirmations = Confirmations(), _ setup: (NotchModel, Confirmations) -> Void) -> some View {
            let model = NotchModel()
            model.notchSize = CGSize(width: 180, height: 32)
            model.reminder = .sample
            setup(model, confirmations)
            return NotchView(model: model, confirmations: confirmations) { _ in }
                .frame(width: 540, height: 420)
                .background(Color(white: 0.85))
        }
        func exchange(_ status: Exchange.Status, step: String? = nil) -> [Exchange] {
            var exchange = Exchange(question: "What's the weather in Delhi?")
            exchange.status = status
            exchange.step = step
            return [exchange]
        }
        try save(notch { _, _ in }, "reminder-1-alone")
        try save(notch { model, _ in
            model.exchanges = exchange(.working, step: "Searching the web")
            model.mode = .conversation
        }, "reminder-2-while-answering")
        try save(notch { model, _ in
            model.exchanges = exchange(.done)
            model.mode = .conversation
        }, "reminder-3-over-answer")
        try save(notch { model, _ in model.mode = .typing }, "reminder-4-while-typing")
        try save(notch { model, _ in
            model.heard = "remind me at six to call mom"
            model.level = 0.6
            model.mode = .listening
        }, "reminder-5-while-talking")
        let asking = Confirmations()
        Task { _ = await asking.ask(Confirmation(title: "Send to Priya?", detail: "“On my way”", action: "Send")) }
        try await Task.sleep(for: .milliseconds(50))
        try save(notch(asking) { model, _ in
            model.exchanges = exchange(.working, step: "Sending to Priya")
            model.mode = .conversation
        }, "reminder-6-with-confirmation")
        try save(notch { model, _ in
            model.reminder = ReminderCard(id: "n", title: "Follow up with Priya about the flat", detail: "Missed at Fri, 9:00 PM · Priya hasn't replied")
        }, "reminder-8-missed")
        try save(notch { model, _ in
            model.reminder = ReminderCard(id: "f", title: "Pay the Airtel bill before the due date on the invoice", detail: "Airtel_Invoice-November-2026-account-1234567890.pdf arrived in Downloads")
        }, "reminder-9-long")
        try save(notch { model, _ in
            model.mode = .setup(.checklist([
                SetupRow(id: "claude", title: "Sign in to Claude Code", why: "Run claude auth login in Terminal", state: .current(action: "Open Terminal")),
                SetupRow(id: "accessibility", title: "Accessibility", why: "So ⌥⌘ works, and Case can use your apps", state: .later),
            ]))
        }, "reminder-10-during-setup")
    }
}
