import AppKit
import Brain
import CaseCore
@testable import Hands
import Testing

/// A real picture of a window, through Case's real tool server, to the real Claude. A window's picture is far bigger
/// than a test picture, so this checks the whole way. Uses the subscription and brings Chrome forward, so only with
/// both CASE_LIVE=1 and CASE_CONTROL=1. The test form opens in a window of its own, so the picture holds no one's tabs.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CASE_LIVE"] == "1" && ProcessInfo.processInfo.environment["CASE_CONTROL"] == "1"))
struct LiveLookTests {
    private static let page = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../HandsTests/Pages/control-form.html").standardized

    @Test func claudeReadsAWindowsPicture() async throws {
        let chrome = try await openPageAlone()
        let picture = try await Control.look(at: chrome)

        let server = try ToolServer(tools: [
            Tool(name: "look", description: "Shows a picture of the window.") { _ in
                Tool.Result("A picture of the window.", image: Tool.Image(data: picture.data, type: "image/jpeg"))
            },
        ])
        defer { server.stop() }
        let agent = ClaudeAgent(.init(model: "haiku", instructions: "Be brief. Use tools when asked.", builtInTools: [], toolServer: try await server.start()))
        var text = ""
        for try await event in agent.send("Call look. What is the page's main heading? Reply with just the heading.") {
            if case .text(let piece) = event { text += piece }
        }
        print("LOOK picture \(picture.width)×\(picture.height), \(picture.data.count / 1024) KB")
        await closePage()
        #expect(text.lowercased().contains("control test"))
        await agent.reset()
    }

    /// The numbers drawn on a picture are ones Claude can read and tie to the right control.
    @Test func claudeReadsTheNumbersOnAPicture() async throws {
        let chrome = try await openPageAlone()
        let listing = try await Control.controls(in: chrome)
        let field = try #require(listing.items.first { $0.label == "Date of birth" })
        let picture = try await Control.look(at: chrome)
        Control.forgetList()

        let server = try ToolServer(tools: [
            Tool(name: "look", description: "Shows a picture of the window, with numbers on its controls.") { _ in
                Tool.Result("A picture of the window.", image: Tool.Image(data: picture.data, type: "image/jpeg"))
            },
        ])
        defer { server.stop() }
        let agent = ClaudeAgent(.init(model: "sonnet", instructions: "Be brief. Use tools when asked.", builtInTools: [], toolServer: try await server.start()))
        var text = ""
        for try await event in agent.send("Call look. Which number is drawn on the date of birth field? Reply with just the number.") {
            if case .text(let piece) = event { text += piece }
        }
        await closePage()
        print("NUMBERS expected \(field.number), Claude said \(text.trimmingCharacters(in: .whitespacesAndNewlines))")
        #expect(text.trimmingCharacters(in: .whitespacesAndNewlines) == "\(field.number)")
        await agent.reset()
    }

    /// The test form in a new Chrome window, its only tab.
    private func openPageAlone() async throws -> NSRunningApplication {
        let chrome = try #require(NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").first)
        _ = try await AppleScript.run("""
            const c = Application("Google Chrome"); const w = c.Window().make(); w.bounds = {x: 120, y: 80, width: 1000, height: 700};
            w.activeTab.url = "\(Self.page.absoluteString)"; c.activate(); "ok"
            """, app: "Chrome")
        try await Task.sleep(for: .seconds(2.5))
        return chrome
    }

    private func closePage() async {
        _ = try? await AppleScript.run(#"Application("Google Chrome").windows().forEach(w => { if (w.activeTab.url().includes("control-form.html")) w.close() })"#, app: "Chrome")
    }
}
