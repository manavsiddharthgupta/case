@testable import Hands
import Testing

struct KeysTests {
    @Test(arguments: [
        ("return", "return"), ("Enter", "return"), ("esc", "escape"), ("cmd+s", "cmd+s"), ("Command+S", "cmd+s"),
        ("cmd+shift+n", "shift+cmd+n"), ("⌘⇧N", nil), ("shift+cmd+delete", "shift+cmd+delete"), ("ctrl+option+cmd+q", "ctrl+option+cmd+q"),
        ("tab", "tab"), ("pagedown", "pagedown"), ("backspace", "delete"), ("cmd++", "cmd++"), ("cmd+=", "cmd+="), ("é", "é"),
        ("C", "shift+c"), ("cmd+S", "cmd+s"), ("cmd+", nil), ("hyper+s", nil), ("f13", nil), ("", nil), ("cmd+ab", nil),
    ])
    func keysAreReadTheSameHoweverTheyreWritten(_ text: String, _ written: String?) {
        #expect(KeyCombo(text)?.description == written)
    }

    @MainActor @Test func lettersComeFromTheUsersKeyboard() {
        let layout = Key.layout()
        #expect(layout.count > 40)
        #expect(Set(["a", "q", "w", "z", "s"].compactMap { layout[Character($0)] }).count == 5, "each letter its own key")
        #expect(!layout.values.contains(Key.special["return"]!))
    }

    /// Shift+c types "C", so a capital comes out as one.
    @MainActor @Test func shiftGivesTheCapital() throws {
        let c = try #require(Key.layout()["c"])
        #expect(Key.character(of: c, shift: true) == "C")
        #expect(Key.character(of: c, shift: false) == "c")
    }

    @Test func datesMustBeReal() {
        #expect(Control.date("1995-04-12")! == (1995, 4, 12))
        #expect(Control.date(" 2026-2-3 ")! == (2026, 2, 3))
        #expect(Control.date("1995-02-30") == nil)
        #expect(Control.date("12/04/1995") == nil)
        #expect(Control.date("soon") == nil)
    }
}
