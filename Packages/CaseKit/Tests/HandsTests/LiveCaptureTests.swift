import AppKit
import AVFoundation
@testable import Hands
import Testing

@Suite(.enabled(if: ProcessInfo.processInfo.environment["CASE_CAPTURE"] == "1"), .serialized)
final class LiveCaptureTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "case-capture-\(UUID().uuidString)", directoryHint: .isDirectory)

    init() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        Control.resume()
    }

    deinit {
        Control.resume()
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Screenshots

    @Test func theWholeScreenIsCapturedAtFullSize() async throws {
        let size = try pixelSize(of: await ScreenCapture.screenshot(of: .screen, in: folder))
        let sizes = await MainActor.run {
            NSScreen.screens.map { CGSize(width: $0.frame.width * $0.backingScaleFactor, height: $0.frame.height * $0.backingScaleFactor) }
        }
        #expect(sizes.contains(size))
    }

    @Test func aWindowIsCapturedWhileShownMinimizedAndHidden() async throws {
        let app = try await openCalculator()
        let shown = try pixelSize(of: await ScreenCapture.screenshot(of: .window(of: app), in: folder))

        let windows: [AXUIElement] = Accessibility.value(AXUIElementCreateApplication(app.processIdentifier), kAXWindowsAttribute) ?? []
        for window in windows { AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanTrue) }
        try await Task.sleep(for: .seconds(1))
        let minimized = try pixelSize(of: await ScreenCapture.screenshot(of: .window(of: app), in: folder))

        app.hide()
        try await Task.sleep(for: .seconds(1))
        let hidden = try pixelSize(of: await ScreenCapture.screenshot(of: .window(of: app), in: folder))
        await Control.switchBack()
        app.terminate()
        #expect(minimized == shown)
        #expect(hidden == shown)
    }

    @Test func stoppedMeansNoScreenshot() async throws {
        Control.stop()
        await #expect(throws: Control.Stopped.self) { try await ScreenCapture.screenshot(of: .screen, in: folder) }
        #expect(try files().isEmpty)
    }

    // MARK: Recordings

    @Test func aRecordingLastsAsLongAsAsked() async throws {
        let recording = try await ScreenCapture.record(.screen, seconds: 3, in: folder)
        let length = try await AVURLAsset(url: recording.file).load(.duration).seconds
        #expect(recording.seconds == 3)
        #expect(abs(length - 3) < 0.6)
        #expect(Screenshots.newestRecording(in: folder, besides: [])?.lastPathComponent == recording.file.lastPathComponent)
        #expect(try files() == [recording.file.lastPathComponent])
        let shown = try #require(await Screenshots.recording(at: recording.file))
        #expect(shown.seconds == 3)
        #expect(shown.picture != nil)
    }

    @Test(arguments: Ending.allCases)
    func endingEarlyKeepsWhatWasRecorded(_ ending: Ending) async throws {
        let start = ContinuousClock.now
        let recording = Task { [folder] in try await ScreenCapture.record(.screen, seconds: 30, in: folder) }
        try await Task.sleep(for: .seconds(2))
        switch ending {
        case .escape: Control.stop()
        case .newQuestion: Control.resume()
        case .droppedCall: recording.cancel()
        }
        let file = try await recording.value.file
        #expect(ContinuousClock.now - start < .seconds(5))
        #expect(try await AVURLAsset(url: file).load(.duration).seconds > 0.5)
    }

    enum Ending: CaseIterable {
        case escape, newQuestion, droppedCall
    }

    @Test func aRecordingThatCantBeSavedLeavesNothing() async throws {
        let missing = folder.appending(path: "missing", directoryHint: .isDirectory)
        await #expect(throws: (any Error).self) { try await ScreenCapture.record(.screen, seconds: 1, in: missing) }
        #expect(try files().isEmpty)
    }

    // MARK: Helpers

    private func openCalculator() async throws -> NSRunningApplication {
        let url = try #require(NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.calculator"))
        let app = try await NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        try await Task.sleep(for: .seconds(2))
        return app
    }

    private func pixelSize(of file: URL) throws -> CGSize {
        let picture = try #require(NSImageRep(contentsOf: file))
        return CGSize(width: picture.pixelsWide, height: picture.pixelsHigh)
    }

    private func files() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: folder.path) }
}
