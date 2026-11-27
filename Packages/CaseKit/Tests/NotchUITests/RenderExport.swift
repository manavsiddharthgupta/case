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
        try save(notch { model, _ in
            model.mode = .setup(Setup(title: "Case needs Accessibility", detail: "So ⌥⌘ works from any app", action: "Allow"))
        }, "setup")
    }
}
