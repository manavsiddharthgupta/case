import Brain
import CaseCore
import Foundation
@testable import Tools
import Testing

@Suite(.enabled(if: ProcessInfo.processInfo.environment["CASE_LIVE_HELPERS"] != nil))
// Runs a real research question through Case's helpers; set CASE_LIVE_HELPERS to run it. It uses Claude and takes about a minute.
struct LiveHelperTests {
    @Test func researchRunsAsAHelper() async throws {
        let agent = ClaudeAgent(.init(instructions: "You are Case. Anything on the web beyond one quick fact goes to the research helper; never run one in the background.",
                                      builtInTools: ["WebSearch", "WebFetch"], helpers: Toolbox.helpers))
        var lines: [String] = []
        var answer = ""
        for try await event in agent.send("Compare the two most popular dosa places in Indiranagar, Bengaluru: which is better for a quick breakfast?") {
            switch event {
            case .text(let text): answer += text
            case .tool(_, let name, _, let parent): lines.append("tool \(name) \(parent == nil ? "main" : "helper")")
            case .toolFinished(_, let failed, let sites): lines.append("finished \(failed ? "failed" : "ok") sites \(sites.count)")
            }
        }
        await agent.reset()
        #expect(lines.first == "tool Agent main")
        #expect(lines.contains { $0.hasSuffix("helper") })
        let searches = lines.filter { $0.hasPrefix("tool WebSearch") }.count, pages = lines.filter { $0.hasPrefix("tool WebFetch") }.count
        print("LIVE \(searches) searches, \(pages) pages")
        // Asked for at most 3 of each; Claude sometimes takes a few more, so this only catches it running away.
        #expect(searches <= 6 && pages <= 6, "research keeps to a handful of searches and pages")
        #expect(!answer.isEmpty)
    }
}
