@testable import Brain
import Testing

/// The version shown at the foot of the window's sidebar, from `claude --version`.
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
