import Brain
import CaseCore
import Foundation
import Testing
import Tools

/// Calls the file tools the way Claude does, on this Mac. Run with CASE_LIVE=1.
@Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["CASE_LIVE"] != nil))
struct LiveFileToolsTests {
    private let tools = Dictionary(uniqueKeysWithValues: Toolbox.tools(notes: nil, reminders: nil) { _ in false }.map { ($0.name, $0) })

    private func call(_ name: String, _ input: JSON) async throws -> Tool.Result {
        try await #require(tools[name]).run(input)
    }

    @Test func findThenRead() async throws {
        let found = try await call("find_files", ["words": "Case rebuild plan", "folder": "~/Developer/case"])
        print(found.text)
        let line = try #require(found.text.split(separator: "\n").first { $0.contains("PLAN.md") })
        let path = line.split(separator: "`").dropFirst().first.map(String.init)

        let read = try await call("read_file", ["path": .string(try #require(path))])
        #expect(!read.isError)
        #expect(read.text.contains("Mac first, model last"))
    }

    @Test func filesNotFoundBySearchAreRefused() async throws {
        let read = try await call("read_file", ["path": "~/Developer/case/README.md"])
        #expect(read.isError)
        let secret = try await call("read_file", ["path": "~/.ssh/id_rsa"])
        #expect(secret.isError && secret.text.contains("private"))
    }
}
