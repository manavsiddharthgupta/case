import AppKit
import ApplicationServices

public enum MenuError: LocalizedError {
    case noMenuBar(String)
    case noSuchItem(String, under: [String], options: [String])
    case dimmed([String])

    public var errorDescription: String? {
        switch self {
        case .noMenuBar(let app): "\(app) has no menus Case can reach."
        case .noSuchItem(let name, let path, let options):
            (path.isEmpty ? "There's no \u{201C}\(name)\u{201D} menu." : "\(Control.written(path)) has no \u{201C}\(name)\u{201D}.")
                + " It has: " + options.joined(separator: ", ") + "."
        case .dimmed(let path): "\(Control.written(path)) is dimmed right now; it may need something selected or open first."
        }
    }
}

extension Control {
    public struct MenuEntry: Sendable, Equatable {
        public var title: String
        public var shortcut: String?
        public var isEnabled: Bool
        public var hasSubmenu: Bool

        public init(title: String, shortcut: String? = nil, isEnabled: Bool = true, hasSubmenu: Bool = false) {
            self.title = title
            self.shortcut = shortcut
            self.isEnabled = isEnabled
            self.hasSubmenu = hasSubmenu
        }
    }

    public enum MenuPlace: Sendable, Equatable {
        case menu(path: [String], entries: [MenuEntry])
        case item(path: [String], isEnabled: Bool)
    }

    @concurrent
    public static func menu(_ path: [String], in app: NSRunningApplication) async throws -> MenuPlace {
        let found = try await followInFront(path, in: app)
        if found.isMenu { return .menu(path: found.path, entries: entries(of: found.element, isMenuBar: found.path.isEmpty)) }
        return .item(path: found.path, isEnabled: Accessibility.attributes(of: found.element).isEnabled)
    }

    @concurrent
    public static func chooseMenu(_ path: [String], in app: NSRunningApplication) async throws {
        try checkNotStopped()
        let found = try await followInFront(path, in: app)
        guard !found.isMenu else { throw MenuError.noSuchItem("", under: found.path, options: []) }
        guard Accessibility.attributes(of: found.element).isEnabled else { throw MenuError.dimmed(found.path) }
        guard AXUIElementPerformAction(found.element, kAXPressAction as CFString) == .success else {
            throw ScreenError.cantClick(written(found.path))
        }
    }

    public static func written(_ path: [String]) -> String {
        path.joined(separator: " \u{203A} ")
    }

    // MARK: Following a path

    private typealias Found = (element: AXUIElement, path: [String], isMenu: Bool)

    private static func followInFront(_ path: [String], in app: NSRunningApplication) async throws -> Found {
        let found = try follow(path, in: app)
        let before = enabledCount(found)
        guard before.enabled < before.all, Accessibility.isChromium(app), await !isFront(app) else { return found }
        try await bringForward(app)
        for _ in 0 ..< 25 {
            let now = try follow(path, in: app)
            if enabledCount(now).enabled > before.enabled { return now }
            try await Task.sleep(for: .milliseconds(100))
        }
        return try follow(path, in: app)
    }

    private static func enabledCount(_ found: Found) -> (enabled: Int, all: Int) {
        guard found.isMenu else { return (Accessibility.attributes(of: found.element).isEnabled ? 1 : 0, 1) }
        let all = entries(of: found.element, isMenuBar: found.path.isEmpty)
        return (all.count { $0.isEnabled }, all.count)
    }

    private static func follow(_ path: [String], in app: NSRunningApplication) throws -> Found {
        try checkAllowed(app, window: frontWindowTitle(of: app))
        let root = AXUIElementCreateApplication(app.processIdentifier)
        guard let bar: AXUIElement = Accessibility.value(root, kAXMenuBarAttribute) else {
            throw MenuError.noMenuBar(app.localizedName ?? "That app")
        }
        var element = bar, titles: [String] = []
        for name in path {
            let choices = choices(in: element, isMenuBar: titles.isEmpty)
            guard let next = match(name, in: choices) else {
                throw MenuError.noSuchItem(name, under: titles, options: choices.prefix(40).map(\.title))
            }
            element = next.element
            titles.append(next.title)
            guard let submenu = submenu(of: element) else {
                if titles.count < path.count { throw MenuError.noSuchItem(path[titles.count], under: titles, options: []) }
                return (element, titles, false)
            }
            element = submenu
        }
        return (element, titles, true)
    }

    private static func choices(in menu: AXUIElement, isMenuBar: Bool) -> [(title: String, element: AXUIElement)] {
        let lines = Accessibility.children(menu).dropFirst(isMenuBar ? 1 : 0).map { element in
            (title: Accessibility.value(element, kAXTitleAttribute) ?? "", element: element)
        }
        return lines.filter { !$0.title.isEmpty && !(isMenuBar && $0.title == "Apple") }
    }

    private static func entries(of menu: AXUIElement, isMenuBar: Bool) -> [MenuEntry] {
        choices(in: menu, isMenuBar: isMenuBar).prefix(80).map { title, element in
            MenuEntry(title: title, shortcut: isMenuBar ? nil : shortcut(of: element),
                      isEnabled: Accessibility.attributes(of: element).isEnabled, hasSubmenu: !isMenuBar && submenu(of: element) != nil)
        }
    }

    private static func match<T>(_ name: String, in choices: [(title: String, element: T)]) -> (title: String, element: T)? {
        let wanted = plain(name)
        if let exact = choices.first(where: { plain($0.title) == wanted }) { return exact }
        let starting = choices.filter { plain($0.title).hasPrefix(wanted) }
        return wanted.isEmpty || starting.count != 1 ? nil : starting[0]
    }

    static func plain(_ title: String) -> String {
        var text = title.lowercased().trimmingCharacters(in: .whitespaces)
        while let last = text.last, last == "…" || last == "." { text.removeLast() }
        return text.trimmingCharacters(in: .whitespaces)
    }

    private static func submenu(of item: AXUIElement) -> AXUIElement? {
        Accessibility.children(item).first { Accessibility.value($0, kAXRoleAttribute) == kAXMenuRole as String }
    }

    private static func shortcut(of item: AXUIElement) -> String? {
        guard let key: String = Accessibility.value(item, "AXMenuItemCmdChar"), !key.isEmpty else { return nil }
        let bits: Int = Accessibility.value(item, "AXMenuItemCmdModifiers") ?? 0
        let symbols = [(4, "⌃"), (2, "⌥"), (1, "⇧")].filter { bits & $0.0 != 0 }.map(\.1).joined()
        return symbols + (bits & 8 == 0 ? "⌘" : "") + key.uppercased()
    }
}
