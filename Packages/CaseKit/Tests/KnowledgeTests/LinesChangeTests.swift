import Foundation
@testable import Knowledge
import Testing

struct LinesChangeTests {
    private let lines = ["Name: Manav Gupta, goes by Manav", "Work: lead engineer", "Projects: askluma, cartbook",
                         "People: Devansh (friend), Saurabh (friend)", "Email: Gmail"]

    private func claude(_ reply: String) -> (String, String) async throws -> String {
        { _, _ in reply }
    }

    @Test func aCorrectionChangesItsLine() async throws {
        let reply = "- Name: Manav Gupta, goes by Manav\n- Work: lead engineer\n- Projects: askluma, cartbook\n"
            + "- People: Devansh (friend), Saurabh (colleague)\n- Email: Gmail"
        let changed = try await LinesChange.apply("Saurabh is a colleague, not a friend", to: lines, ask: claude(reply))
        #expect(changed[3] == "People: Devansh (friend), Saurabh (colleague)")
        #expect(Set(changed).subtracting(lines) == ["People: Devansh (friend), Saurabh (colleague)"])
    }

    @Test func claudeIsGivenTheListAndTheRequest() async throws {
        var sent = ""
        _ = try await LinesChange.apply("I live in Bengaluru", to: lines) { text, instructions in
            sent = text
            #expect(instructions.contains("Keep every other line exactly"))
            return "- Name: Manav\n- Lives in Bengaluru"
        }
        #expect(sent.contains("- People: Devansh (friend), Saurabh (friend)"))
        #expect(sent.hasSuffix("I live in Bengaluru"))
    }

    @Test func wordsAroundTheListAndCodeFencesAreIgnored() {
        let reply = "Sure! Here's the updated list:\n```\n- Name: Manav\n* Work: lead engineer\n• Lives in Pune\n```\nLet me know!"
        #expect(LinesChange.parse(reply) == ["Name: Manav", "Work: lead engineer", "Lives in Pune"])
    }

    @Test func aReplyWithoutMarkersStillCounts() {
        #expect(LinesChange.parse("Name: Manav\n\nWork: lead engineer") == ["Name: Manav", "Work: lead engineer"])
    }

    @Test func anEmptyRequestAsksNothing() async {
        await #expect(throws: LinesChange.Failure.nothingAsked) {
            try await LinesChange.apply("   \n", to: lines, ask: claude("- x"))
        }
    }

    @Test func anEmptyReplyChangesNothing() async {
        await #expect(throws: LinesChange.Failure.noList) {
            try await LinesChange.apply("I moved to Pune", to: lines, ask: claude(""))
        }
    }

    @Test func aReplyThatLosesMostOfTheListIsRefused() async {
        await #expect(throws: LinesChange.Failure.tooMuchGone) {
            try await LinesChange.apply("I moved to Pune", to: lines, ask: claude("- Lives in Pune"))
        }
    }

    @Test func removingOnPurposeIsFine() async throws {
        let changed = try await LinesChange.apply("Forget my projects and work, and email", to: lines,
                                                     ask: claude("- Name: Manav Gupta, goes by Manav\n- People: Devansh (friend), Saurabh (friend)"))
        #expect(changed.count == 2)
    }

    @Test func forgettingEverythingLeavesNothing() async throws {
        let changed = try await LinesChange.apply("Forget everything about me", to: lines, ask: claude("(nothing yet)"))
        #expect(changed.isEmpty)
    }

    @Test func startingFromNothing() async throws {
        var sent = ""
        let changed = try await LinesChange.apply("My name is Manav", to: []) { text, _ in
            sent = text
            return "- Name: Manav"
        }
        #expect(sent.contains("(nothing yet)"))
        #expect(changed == ["Name: Manav"])
    }

    @Test func hindiRemoveWordsCount() {
        #expect(LinesChange.isAskingToRemove("projects hata do"))
        #expect(LinesChange.isAskingToClear("sab mita do"))
        #expect(!LinesChange.isAskingToRemove("Saurabh is a colleague"))
    }

    @Test func whenClaudeCantBeReachedItSaysSo() async {
        struct Offline: Error {}
        await #expect(throws: Offline.self) {
            try await LinesChange.apply("I moved", to: lines) { _, _ in throw Offline() }
        }
    }
}
