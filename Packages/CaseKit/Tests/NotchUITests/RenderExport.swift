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
                .frame(width: 480, height: 300)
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
                .frame(width: 480, height: height).background(Color(white: 0.85)), "notice-" + name)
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
                .frame(width: 480, height: 420)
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
            model.mode = .setup(Setup(title: "Sign in to Claude Code", detail: "Run claude auth login in Terminal", action: "Open Terminal"))
        }, "reminder-10-during-setup")
        try save(notch { model, _ in
            model.mode = .setup(Setup(title: "Case needs Accessibility", detail: "So ⌥⌘ works from any app", action: "Allow"))
        }, "setup")
    }
}
