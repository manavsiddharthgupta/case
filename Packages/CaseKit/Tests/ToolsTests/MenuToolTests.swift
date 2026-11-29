@testable import Hands
@testable import Tools
import Testing

struct MenuToolTests {
    @Test func pathsAreWrittenEitherWay() {
        #expect(ControlTools.menuPath("File > Export…") == ["File", "Export…"])
        #expect(ControlTools.menuPath(" File › Open Recent ›plan.md ") == ["File", "Open Recent", "plan.md"])
        #expect(ControlTools.menuPath("") == [])
        #expect(ControlTools.menuPath(" > ") == [])
    }

    @Test func namesMatchWithoutCaseOrDots() {
        #expect(Control.plain("Export…") == "export")
        #expect(Control.plain("Save As...") == "save as")
        #expect(Control.plain("  Zoom In ") == "zoom in")
    }

    @Test func theMenuBarIsOneLine() {
        let entries = ["Chrome", "File", "Edit"].map { Control.MenuEntry(title: $0) }
        #expect(ControlTools.describe(menu: [], entries: entries, app: "Google Chrome") == "Google Chrome's menus: Chrome, File, Edit")
    }

    @Test func aMenuShowsShortcutsSubmenusAndDimmedItems() {
        let entries = [
            Control.MenuEntry(title: "New", shortcut: "⌘N"),
            Control.MenuEntry(title: "Open Recent", hasSubmenu: true),
            Control.MenuEntry(title: "Export…", shortcut: "⇧⌘E"),
            Control.MenuEntry(title: "Print…", shortcut: "⌘P", isEnabled: false),
        ]
        #expect(ControlTools.describe(menu: ["File"], entries: entries, app: "Pages") == """
            File:
            - New (⌘N)
            - Open Recent ›
            - Export… (⇧⌘E)
            - Print… (⌘P) (dimmed)
            """)
    }

    @Test func saysWhenDimmedMayOnlyMeanBehind() {
        let entries = [Control.MenuEntry(title: "Reload This Page", shortcut: "⌘R", isEnabled: false)]
        #expect(ControlTools.describe(menu: ["View"], entries: entries, app: "Google Chrome", isBehind: true).hasSuffix(
            "(Google Chrome is behind other apps; some apps show items dimmed until they're in front.)"))
        #expect(!ControlTools.describe(menu: ["View"], entries: entries, app: "Google Chrome", isBehind: false).contains("behind"))
    }
}
