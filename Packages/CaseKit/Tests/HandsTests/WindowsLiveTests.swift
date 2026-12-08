import AppKit
@testable import Hands
import Testing

/// Moves real windows on this Mac, so it only runs when asked: CASE_LIVE_WINDOWS=1 swift test --filter WindowsLiveTests
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CASE_LIVE_WINDOWS"] == "1"), .serialized)
struct WindowsLiveTests {
    init() {
        _ = NSApplication.shared
    }

    private func running(_ bundle: String) async throws -> NSRunningApplication {
        let url = try #require(NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle))
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = false
        let app = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        try await Task.sleep(for: .seconds(1.5))
        return app
    }

    private func window(of app: NSRunningApplication) -> AXUIElement? {
        let windows: [AXUIElement] = Accessibility.value(AXUIElementCreateApplication(app.processIdentifier), kAXWindowsAttribute) ?? []
        return windows.first { Accessibility.value($0, kAXSubroleAttribute) == kAXStandardWindowSubrole as String && !Windows.isFileDialog($0) }
    }

    @Test func aFullScreenWindowComesOutAndSplitsWithAFixedSizeOne() async throws {
        let editor = try await running("com.apple.TextEdit")
        let calculator = try await running("com.apple.calculator")
        if window(of: editor) == nil {
            NSAppleScript(source: "tell application \"TextEdit\" to make new document")?.executeAndReturnError(nil)
            try await Task.sleep(for: .seconds(1))
        }
        let text = try #require(window(of: editor))
        if !Windows.isFullScreen(text) {
            editor.activate()
            try await Task.sleep(for: .milliseconds(500))
            AXUIElementSetAttributeValue(text, "AXFullScreen" as CFString, kCFBooleanTrue)
            try await Task.sleep(for: .seconds(2.5))
        }
        #expect(Windows.isFullScreen(text))

        let said = try await Windows.place([
            .init(app: editor, place: .left), .init(app: calculator, place: .right),
        ], on: "laptop")
        print(said.joined(separator: "\n"))
        #expect(!Windows.isFullScreen(text))
        let frame = try #require(Windows.frame(of: text))
        let screen = try #require(NSScreen.screens.first { CGDisplayIsBuiltin(($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! NSNumber).uint32Value) != 0 })
        #expect(abs(frame.width - screen.visibleFrame.width / 2) < 4)
        #expect(said.first?.contains("took it out of that first") == true)
        #expect(said.count >= 2)

        let back = try await Windows.place([.init(app: editor, place: .fullScreen)])
        print(back.joined(separator: "\n"))
        #expect(Windows.isFullScreen(text))
        AXUIElementSetAttributeValue(text, "AXFullScreen" as CFString, kCFBooleanFalse)
        try await Task.sleep(for: .seconds(1.5))
        await quit(editor, calculator)
    }

    private func quit(_ apps: NSRunningApplication...) async {
        for app in apps { app.terminate() }
        for _ in 0 ..< 50 where apps.contains(where: { !$0.isTerminated }) { try? await Task.sleep(for: .milliseconds(100)) }
    }

    @Test func aWindowGoesToTheOtherScreen() async throws {
        let external = NSScreen.screens.first { CGDisplayIsBuiltin(($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as! NSNumber).uint32Value) == 0 }
        guard let external else { return }
        let editor = try await running("com.apple.TextEdit")
        if window(of: editor) == nil {
            NSAppleScript(source: "tell application \"TextEdit\" to make new document")?.executeAndReturnError(nil)
            try await Task.sleep(for: .seconds(1))
        }
        let text = try #require(window(of: editor))
        let said = try await Windows.place([.init(app: editor, place: .rightThird)], on: "external")
        print(said.joined(separator: "\n"))
        let frame = try #require(Windows.frame(of: text))
        let area = await MainActor.run { Screens.topLeft(external.visibleFrame) }
        #expect(abs(frame.maxX - area.maxX) < 4 && abs(frame.minY - area.minY) < 4)
        #expect(abs(frame.width - area.width / 3) < 4 && abs(frame.height - area.height) < 4)
        await quit(editor)
    }

    @Test func aFullScreenWindowOnAnotherDesktopIsFoundAndBroughtBack() async throws {
        let home = try #require(NSWorkspace.shared.frontmostApplication)
        let editor = try await running("com.apple.TextEdit")
        NSAppleScript(source: "tell application \"TextEdit\" to make new document")?.executeAndReturnError(nil)
        editor.activate()
        try await Task.sleep(for: .seconds(1))
        let text = try #require(window(of: editor))
        AXUIElementSetAttributeValue(text, "AXFullScreen" as CFString, kCFBooleanTrue)
        try await Task.sleep(for: .seconds(2.5))
        #expect(Windows.isFullScreen(text))
        home.activate()
        try await Task.sleep(for: .seconds(2))
        print("TextEdit windows Accessibility lists from the other desktop:", window(of: editor) == nil ? "none" : "some")

        let said = try await Windows.place([.init(app: editor, place: .left)], on: "laptop")
        print(said.joined(separator: "\n"))
        #expect(said.first?.hasPrefix("TextEdit is on the left.") == true)
        #expect(said.first?.contains("took it out of that first") == true)
        #expect(!Windows.isFullScreen(text))
        await quit(editor)
        home.activate()
    }
}
