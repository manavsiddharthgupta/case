import Foundation
import Safety
import Testing

struct LinkPolicyTests {
    @Test(arguments: [
        ("example.com", "https://example.com"),
        ("https://github.com/x", "https://github.com/x"),
        ("localhost:3000", "https://localhost:3000"),
        ("spotify:search:jazz", "spotify:search:jazz"),
        ("  slack://open ", "slack://open"),
    ])
    func opens(_ address: String, _ expected: String) {
        #expect(LinkPolicy.check(address) == .open(URL(string: expected)!))
    }

    @Test(arguments: ["file:///etc/passwd", "javascript:alert(1)", "ssh://host", "facetime:123", "vscode://x", "https://", ""])
    func refuses(_ address: String) {
        guard case .refuse = LinkPolicy.check(address) else {
            Issue.record("opened \(address)")
            return
        }
    }
}
