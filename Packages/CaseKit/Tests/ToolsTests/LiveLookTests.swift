import AppKit
import Brain
import CaseCore
@testable import Hands
import Testing

/// A real picture of a window, through Case's real tool server, to the real Claude. A window's picture is far bigger
/// than a test picture, so this checks the whole way. Uses the subscription and brings Chrome forward, so only with
/// both CASE_LIVE=1 and CASE_CONTROL=1. The page is the test form, so no one's data is sent.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CASE_LIVE"] == "1" && ProcessInfo.processInfo.environment["CASE_CONTROL"] == "1"))
struct LiveLookTests {
    private static let page = URL(filePath: #filePath).deletingLastPathComponent()
        .appending(path: "../HandsTests/Pages/control-form.html").standardized

    @Test func claudeReadsAWindowsPicture() async throws {
        let chrome = try #require(NSRunningApplication.runningApplications(withBundleIdentifier: "com.google.Chrome").first)
        let chromeURL = try #require(NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.Chrome"))
        _ = try await NSWorkspace.shared.open([Self.page], withApplicationAt: chromeURL, configuration: .init())
        try await Task.sleep(for: .seconds(2))
        defer {
            Task {
                _ = try? await AppleScript.run(#"Application("Google Chrome").windows().forEach(w => w.tabs().slice().reverse().forEach(t => { if (t.url().includes("control-form.html")) t.close() }))"#, app: "Chrome")
            }
        }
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
        #expect(text.lowercased().contains("control test"))
        await agent.reset()
    }
}
