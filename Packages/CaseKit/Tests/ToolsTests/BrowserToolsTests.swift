@testable import Hands
@testable import Tools
import Testing

struct BrowserToolsTests {
    private func tab(_ id: String, _ window: String, _ title: String, _ url: String, active: Bool = false) -> Chrome.Tab {
        Chrome.Tab(id: id, window: window, title: title, url: url, isActive: active)
    }

    @Test func oneWindowIsAPlainList() {
        let list = BrowserTools.list([tab("1", "w", "Inbox", "https://mail.google.com/u/0", active: true), tab("2", "w", "Docs", "https://docs.google.com/")])
        #expect(list == "- [1] Inbox — mail.google.com (showing)\n- [2] Docs — docs.google.com")
    }

    @Test func severalWindowsAreNumberedInOrder() {
        let list = BrowserTools.list([tab("1", "b", "A", "https://a.com"), tab("2", "a", "B", "https://b.com")])
        #expect(list == "Window 1:\n- [1] A — a.com\nWindow 2:\n- [2] B — b.com")
    }

    @Test func longTitlesAreShortened() {
        let list = BrowserTools.list([tab("1", "w", String(repeating: "x", count: 120), "https://a.com")])
        #expect(list.contains(String(repeating: "x", count: 79) + "…"))
    }

    @Test func noTabs() {
        #expect(BrowserTools.list([]) == "Chrome has no tabs open.")
    }
}
