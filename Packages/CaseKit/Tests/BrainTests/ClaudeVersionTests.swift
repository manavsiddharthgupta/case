@testable import Brain
import Testing

struct ClaudeVersionTests {
    @Test(arguments: [
        ("2.1.4 (Claude Code)", "2.1.4"),
        ("2.1.4 (Claude Code)\n", "2.1.4"),
        ("claude 2.10.0-beta.3", "2.10.0"),
        ("", nil),
        ("error: unknown option", nil),
        ("version 7", nil),
    ] as [(String, String?)])
    func versions(output: String, version: String?) {
        #expect(ClaudeCLI.versionNumber(in: output) == version)
    }
}
