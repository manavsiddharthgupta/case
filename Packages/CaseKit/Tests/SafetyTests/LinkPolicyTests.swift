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

/// The link a note keeps of a web page: enough to open it again, and nothing that signs anyone in.
struct LinkKeepingTests {
    private func kept(_ address: String) -> String? {
        URL(string: address).flatMap(LinkPolicy.forNotes)?.absoluteString
    }

    @Test(arguments: [
        "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=42",
        "https://www.google.com/search?q=upi+limits%2Bfees",
        "https://en.wikipedia.org/wiki/Unified_Payments_Interface#History",
        "https://www.amazon.in/dp/B0C1XYZ?ref_=nav_signin&th=1",
        "https://docs.google.com/document/d/1AbCdEfGhIjKlMnOpQrStUvWxYz/edit",
        "http://localhost:3000/notes",
    ])
    func everydayLinksStayAsTheyAre(_ address: String) {
        #expect(kept(address) == address)
    }

    @Test(arguments: [
        ("https://user:hunter2@site.com/x", "https://site.com/x"),
        ("https://site.com/a?utm_source=x&id=5&utm_medium=y&fbclid=z&gclid=w", "https://site.com/a?id=5"),
        ("https://site.com/callback?code=4/0Adeu5B&state=xyz", "https://site.com/callback"),
        ("https://site.com/reset?Token=abc123&lang=en", "https://site.com/reset?lang=en"),
        ("https://site.com/a?access%5Ftoken=abc", "https://site.com/a"),
        ("https://b.s3.amazonaws.com/f.pdf?X-Amz-Credential=a&X-Amz-Signature=b&X-Amz-Security-Token=c", "https://b.s3.amazonaws.com/f.pdf"),
        ("https://site.com/app#access_token=abc&expires_in=3600", "https://site.com/app"),
        ("https://site.com/join?sessionid=9f8e&room=42", "https://site.com/join?room=42"),
        ("HTTPS://site.com/a", "https://site.com/a"),
    ])
    func signInsAndTrackingAreTakenOut(_ address: String, _ expected: String) {
        #expect(kept(address) == expected)
    }

    @Test(arguments: [
        "chrome://newtab/", "about:blank", "file:///Users/me/Downloads/a.pdf", "javascript:alert(1)",
        "data:text/html,hi", "chrome-extension://abcdef/page.html", "mailto:a@b.com", "https:///path-without-site",
    ])
    func onlyWebPagesAreKept(_ address: String) {
        #expect(kept(address) == nil)
    }

    @Test func aVeryLongLinkLosesItsQueryOrIsNotKept() {
        let long = String(repeating: "x", count: 3_000)
        #expect(kept("https://site.com/a?q=\(long)") == "https://site.com/a")
        #expect(kept("https://site.com/\(long)") == nil)
    }

    @Test func aLinkCanNeverEndANoteLinesHiddenPart() {
        let address = kept("https://site.com/a-->b <!-- c")
        #expect(address?.contains("-->") != true && address?.contains(" ") != true)
    }
}
