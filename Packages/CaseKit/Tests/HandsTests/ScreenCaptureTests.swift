import Foundation
@testable import Hands
import Testing

struct ScreenCaptureTests {
    let folder = URL(filePath: "/tmp/shots", directoryHint: .isDirectory)
    // 7 December 2026, 10:12:03 in this Mac's time zone
    let date = Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 10, minute: 12, second: 3))!

    @Test func namedTheWayMacOSNamesThem() {
        let us = Locale(identifier: "en_US"), uk = Locale(identifier: "en_GB")
        let file = ScreenCapture.freeName(in: folder, "Screenshot", at: date, type: "png", locale: us) { _ in false }
        #expect(file.lastPathComponent == "Screenshot 2026-12-07 at 10.12.03 AM.png")
        let video = ScreenCapture.freeName(in: folder, "Screen Recording", at: date, type: "mov", locale: uk) { _ in false }
        #expect(video.lastPathComponent == "Screen Recording 2026-12-07 at 10.12.03.mov")
    }

    @Test func aTakenNameGetsANumber() {
        let taken: Set = ["Screenshot 2026-12-07 at 10.12.03.png", "Screenshot 2026-12-07 at 10.12.03 (2).png"]
        let file = ScreenCapture.freeName(in: folder, "Screenshot", at: date, type: "png", locale: Locale(identifier: "en_GB")) {
            taken.contains($0.lastPathComponent)
        }
        #expect(file.lastPathComponent == "Screenshot 2026-12-07 at 10.12.03 (3).png")
    }

    @Test func recordingsLastBetweenOneSecondAndTwoMinutes() {
        #expect(ScreenCapture.clampedLength(0) == 1)
        #expect(ScreenCapture.clampedLength(30) == 30)
        #expect(ScreenCapture.clampedLength(600) == 120)
    }
}
