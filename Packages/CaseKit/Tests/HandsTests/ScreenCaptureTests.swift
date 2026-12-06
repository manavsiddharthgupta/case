import CoreGraphics
import Foundation
@testable import Hands
import Testing

struct ScreenCaptureTests {
    let folder = URL(filePath: "/tmp/shots", directoryHint: .isDirectory)
    let date = Calendar(identifier: .gregorian).date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 10, minute: 12, second: 3))!

    // MARK: Names

    @Test(arguments: [("en_US", "10.12.03 AM"), ("en_GB", "10.12.03"), ("de_DE", "10.12.03")])
    func namedTheWayMacOSNamesThem(locale: String, time: String) {
        let file = ScreenCapture.freeName(in: folder, "Screenshot", at: date, type: "png", locale: Locale(identifier: locale)) { _ in false }
        #expect(file.lastPathComponent == "Screenshot 2026-12-07 at \(time).png")
    }

    @Test func aTakenNameGetsANumber() {
        let taken: Set = ["Screen Recording 2026-12-07 at 10.12.03.mov", "Screen Recording 2026-12-07 at 10.12.03 (2).mov"]
        let file = ScreenCapture.freeName(in: folder, "Screen Recording", at: date, type: "mov", locale: Locale(identifier: "en_GB")) {
            taken.contains($0.lastPathComponent)
        }
        #expect(file.lastPathComponent == "Screen Recording 2026-12-07 at 10.12.03 (3).mov")
    }

    // MARK: Saving

    @Test func aSavedScreenshotCountsAsOne() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = try ScreenCapture.save(picture(), to: folder.appending(path: "Screenshot.png"))
        #expect(Screenshots.isScreenshot(file))
        #expect(Screenshots.newest(in: folder, besides: [])?.lastPathComponent == "Screenshot.png")
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["Screenshot.png"])
    }

    @Test func aFolderThatIsGoneIsAnError() {
        let file = URL(filePath: "/tmp/\(UUID().uuidString)/Screenshot.png")
        #expect(throws: (any Error).self) { try ScreenCapture.save(picture(), to: file) }
    }

    private func picture() throws -> CGImage {
        let context = CGContext(data: nil, width: 20, height: 10, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        return try #require(context?.makeImage())
    }

    // MARK: Recording

    @Test(arguments: [(-5, 1), (0, 1), (30, 30), (120, 120), (600, 120)])
    func recordingsLastBetweenOneSecondAndTwoMinutes(asked: Int, length: Int) {
        #expect(ScreenCapture.clampedLength(asked) == length)
    }

    // MARK: Windows

    @Test func aTitledWindowBeatsAnUntitledStripInFrontOfIt() {
        #expect(ScreenCapture.pick(from: [window(1, titled: false), window(2), window(3, onScreen: false)]) == 2)
        #expect(ScreenCapture.pick(from: [window(1, titled: false), window(3, onScreen: false)]) == 3)
    }

    @Test func theFrontWindowWins() {
        #expect(ScreenCapture.pick(from: [window(1, onScreen: false), window(2), window(3)]) == 2)
    }

    @Test func aSmallTitledWindowLikeCalculatorCounts() {
        #expect(ScreenCapture.pick(from: [window(1, width: 230, height: 408)]) == 1)
    }

    @Test func stripsAndHelpersDontCount() {
        #expect(ScreenCapture.pick(from: [
            window(1, titled: false, width: 1920, height: 82), window(2, titled: false, width: 1269, height: 178), window(3, width: 1, height: 1),
        ]) == nil)
        #expect(ScreenCapture.pick(from: []) == nil)
    }

    private func window(_ id: CGWindowID, titled: Bool = true, onScreen: Bool = true, width: Double = 1200, height: Double = 800) -> ScreenCapture.Candidate {
        ScreenCapture.Candidate(id: id, isTitled: titled, isOnScreen: onScreen, size: CGSize(width: width, height: height))
    }
}
