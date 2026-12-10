import Foundation
@testable import Knowledge
import Testing

@Suite(.enabled(if: ProcessInfo.processInfo.environment["CASE_LIVE"] != nil))
struct LiveLinesChangeTests {
    private let lines = ["Name: Manav Gupta, goes by Manav", "Work: software engineer, lead engineer (prefers not to share company name)",
                         "Projects: askluma, cartbook, and several others",
                         "People: papa (their dad), Nayansi (their sister), Devansh (friend), Saurabh (friend)",
                         "Email: Gmail", "Calendar: Google Calendar", "Languages: English and Hindi, often mixed"]

    @Test func aCorrectionAndAnAddition() async throws {
        let changed = try await LinesChange.apply("Saurabh is a colleague, not a friend. Aur main Bengaluru mein rehta hoon", to: lines)
        print("LIVE\n" + changed.joined(separator: "\n"))
        let new = Set(changed).subtracting(lines)
        #expect(changed.contains(lines[0]) && changed.contains(lines[1]) && changed.contains(lines[4]), "untouched lines stay word for word")
        #expect(new.contains { $0.contains("Saurabh") && $0.lowercased().contains("colleague") })
        #expect(new.contains { $0.contains("Bengaluru") })
        #expect(new.count <= 2)
    }

    @Test func somethingNotAboutTheUserChangesNothing() async throws {
        let changed = try await LinesChange.apply("What's the weather in Delhi?", to: lines)
        #expect(changed == lines)
    }

    private func apps(_ request: String, _ knows: Knows) async throws -> Knows {
        try await AppsChange.ask(request, knowing: knows).applied(to: knows)
    }

    @Test func oneBoxChangesTheRightAppAndKeepsItShort() async throws {
        let start = Knows(apps: [.messages: "You text Mom in Hindi."])
        let request = "chrome: i have 6 profile\n- main (manav)\n- personal (manav)\n- for random purpose Delton\n- keogramlabs its work\n- 3ssmartship work\n- digitaldome deprecated"
        let added = try await apps(request, start)
        let chrome = added.apps[.chrome] ?? ""
        print("CHROME:", chrome)
        #expect(!chrome.contains("\n") && chrome.contains("keogramlabs") && chrome.contains("Delton"))
        #expect(added.apps[.messages] == "You text Mom in Hindi.", "other apps stay as they were")
        let renamed = try await apps("digitaldome rename to digital domi", added)
        print("CHROME:", renamed.apps[.chrome] ?? "")
        #expect(renamed.apps[.chrome]?.contains("digital domi") == true && renamed.apps[.chrome]?.contains("Delton") == true)
        let removed = try await apps("remove the Delton profile from chrome", renamed)
        print("CHROME:", removed.apps[.chrome] ?? "")
        #expect(removed.apps[.chrome]?.contains("Delton") == false && removed.apps[.chrome]?.contains("keogramlabs") == true)
        let reminders = try await apps("evening means 7 pm for my reminders", removed)
        print("REMINDERS:", reminders.apps[.reminders] ?? "")
        #expect(reminders.apps[.reminders]?.contains("7") == true)
        #expect(reminders.apps[.chrome] == removed.apps[.chrome])
    }
}
