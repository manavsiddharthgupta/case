import AppKit
import CaseCore

/// Google Chrome's tabs, through Chrome's own scripting. Incognito windows are left out.
public enum Chrome {
    public struct Tab: Sendable, Equatable {
        public var id: String
        public var window: String
        public var title: String
        public var url: String
        public var isActive: Bool
    }

    public enum Failure: LocalizedError {
        case notOpen
        case noSuchTab(String)

        public var errorDescription: String? {
            switch self {
            case .notOpen: "Chrome isn't open."
            case .noSuchTab(let id): "No tab \(id) is open. List the tabs again."
            }
        }
    }

    static let bundleID = "com.google.Chrome"

    /// Asked on the main thread: off it, the list of running apps can come back empty.
    @MainActor
    public static var isOpen: Bool {
        NSWorkspace.shared.runningApplications.contains { $0.bundleIdentifier == bundleID && !$0.isTerminated }
    }

    /// Every tab in Chrome's normal windows, front window first.
    public static func tabs() async throws -> [Tab] {
        // Scripting an app that isn't running would start it.
        guard await isOpen else { throw Failure.notOpen }
        let output = try await AppleScript.run("""
            const w = Application("Google Chrome").windows;
            JSON.stringify({ id: w.id(), mode: w.mode(), active: w.activeTabIndex(), tabID: w.tabs.id(), title: w.tabs.title(), url: w.tabs.url() })
            """, app: "Chrome")
        return tabs(from: try JSON(data: Data(output.utf8)))
    }

    /// The address of the tab showing in Chrome's front window, or nil if Case can't ask.
    public static func frontURL() async -> String? {
        guard await isOpen else { return nil }
        return try? await AppleScript.run("Application(\"Google Chrome\").windows[0].activeTab.url()", app: "Chrome")
    }

    /// The page the user is looking at, when Chrome is the app in front: the tab showing in its front window.
    /// Nil for an incognito window, or when Case can't ask.
    public static func pageInFront() async -> URL? {
        let front = await MainActor.run { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
        guard front == bundleID else { return nil }
        let script = """
            const w = Application("Google Chrome").windows[0];
            w.mode() === "incognito" ? "" : w.activeTab.url()
            """
        return (try? await AppleScript.run(script, app: "Chrome")).flatMap(URL.init(string:))
    }

    /// Brings the tab's window to the front and shows the tab.
    public static func show(_ tab: Tab) async throws {
        try await perform(tab, """
            const w = chrome.windows.byId(Number(argv[0]));
            w.activeTabIndex = w.tabs.id().map(String).indexOf(argv[1]) + 1;
            w.index = 1;
            chrome.activate();
            """)
    }

    public static func close(_ tab: Tab) async throws {
        try await perform(tab, "chrome.windows.byId(Number(argv[0])).tabs.byId(Number(argv[1])).close();")
    }

    private static func perform(_ tab: Tab, _ body: String) async throws {
        guard await isOpen else { throw Failure.notOpen }
        let script = "function run(argv) { const chrome = Application(\"Google Chrome\"); \(body) }"
        _ = try await AppleScript.run(script, app: "Chrome", [tab.window, tab.id])
    }

    /// Chrome answers with one list per window, so tab i of window w is `title[w][i]`.
    static func tabs(from windows: JSON) -> [Tab] {
        let ids = windows["id"]?.array ?? []
        return ids.indices.flatMap { w -> [Tab] in
            guard windows["mode"]?.array?[w].string != "incognito" else { return [] }
            let active = windows["active"]?.array?[w].int ?? 0
            let column = { (key: String) in windows[key]?.array?[w].array ?? [] }
            let tabIDs = column("tabID"), titles = column("title"), urls = column("url")
            return tabIDs.indices.map { t in
                Tab(
                    id: plain(tabIDs[t]),
                    window: plain(ids[w]),
                    title: titles[safe: t]?.string ?? "",
                    url: urls[safe: t]?.string ?? "",
                    isActive: t + 1 == active
                )
            }
        }
    }

    /// Chrome gives ids as strings or numbers, depending on the version.
    private static func plain(_ value: JSON) -> String {
        value.string ?? value.int.map(String.init) ?? value.text()
    }
}

private extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}
