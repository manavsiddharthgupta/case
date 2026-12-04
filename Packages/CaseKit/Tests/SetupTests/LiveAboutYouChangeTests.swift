import Foundation
@testable import Setup
import Testing

/// Telling the real Claude what to change. Run with CASE_LIVE=1; nothing is saved.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["CASE_LIVE"] != nil))
struct LiveAboutYouChangeTests {
    private let lines = ["Name: Manav Gupta, goes by Manav", "Work: software engineer, lead engineer (prefers not to share company name)",
                         "Projects: askluma, cartbook, and several others",
                         "People: papa (their dad), Nayansi (their sister), Devansh (friend), Saurabh (friend)",
                         "Email: Gmail", "Calendar: Google Calendar", "Languages: English and Hindi, often mixed"]

    @Test func aCorrectionAndAnAddition() async throws {
        let changed = try await AboutYouChange.apply("Saurabh is a colleague, not a friend. Aur main Bengaluru mein rehta hoon", to: lines)
        print("LIVE\n" + changed.joined(separator: "\n"))
        let new = AboutYouChange.newLines(changed, comparedWith: lines)
        #expect(changed.contains(lines[0]) && changed.contains(lines[1]) && changed.contains(lines[4]), "untouched lines stay word for word")
        #expect(new.contains { $0.contains("Saurabh") && $0.lowercased().contains("colleague") })
        #expect(new.contains { $0.contains("Bengaluru") })
        #expect(new.count <= 2)
    }

    @Test func somethingNotAboutTheUserChangesNothing() async throws {
        let changed = try await AboutYouChange.apply("What's the weather in Delhi?", to: lines)
        #expect(changed == lines)
    }
}
