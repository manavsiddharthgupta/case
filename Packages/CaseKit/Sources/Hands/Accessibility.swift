import AppKit
import ApplicationServices
import Synchronization

public enum ScreenError: LocalizedError {
    case noWindow(String)
    case hidden(String)
    case empty(String)
    case staleControl
    case cantClick(String)
    case cantType(String)

    public var errorDescription: String? {
        switch self {
        case .noWindow(let app): "\(app) has no window open."
        case .hidden(let app):
            "\(app) only shares a page while its window is showing. Bring it to the front first (browser_tabs show for Chrome)."
        case .empty(let app): "Case couldn't read any text in \(app)'s window."
        case .staleControl: "That control is gone. List the controls again."
        case .cantClick(let label): "\(label) can't be clicked from here."
        case .cantType(let label): "Case can't type into \(label)."
        }
    }
}

/// The Accessibility calls page reading and clicking share. Case already has Accessibility for its hotkey.
enum Accessibility {
    /// An app's front window, and the web page inside it when it's a browser or Electron app.
    struct Window {
        var app: String
        var title: String
        var element: AXUIElement
        var page: AXUIElement?
    }

    @concurrent
    static func frontWindow(of app: NSRunningApplication) async throws -> Window {
        let name = app.localizedName ?? "The app"
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 1)
        let isChromium = isChromium(app)
        // Chrome and Electron build their page tree only for assistive apps, and only for a window that's showing.
        let isFirstAsk = isChromium && switchedOn.withLock { $0.insert(app.processIdentifier).inserted }
        if isFirstAsk {
            AXUIElementSetAttributeValue(root, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
            AXUIElementSetAttributeValue(root, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        }
        guard let window = standardWindow(of: root) else { throw ScreenError.noWindow(name) }
        var title: String = value(window, kAXTitleAttribute) ?? ""
        // "Page – Audio playing - Google Chrome – Profile" → "Page – Audio playing"
        if let suffix = title.range(of: " - \(name)") { title = String(title[..<suffix.lowerBound]) }

        let page = isFirstAsk ? await waitForWebArea(in: window) : webArea(in: window)
        if isChromium, page == nil, await !MainActor.run(body: { app.isActive }) { throw ScreenError.hidden(name) }
        return Window(app: name, title: title, element: window, page: page)
    }

    /// Chromium apps already asked to build their page tree, so only the first ask waits for it.
    private static let switchedOn = Mutex<Set<pid_t>>([])

    /// The window the user works in. The focused one can be a popup, like Chrome's address suggestions.
    private static func standardWindow(of root: AXUIElement) -> AXUIElement? {
        let isStandard = { (window: AXUIElement) in value(window, kAXSubroleAttribute) == kAXStandardWindowSubrole as String }
        let candidates = [value(root, kAXFocusedWindowAttribute), value(root, kAXMainWindowAttribute)].compactMap { $0 as AXUIElement? }
            + (value(root, kAXWindowsAttribute) as [AXUIElement]? ?? [])
        return candidates.first(where: isStandard) ?? candidates.first
    }

    /// The page itself in a browser window, without the tab strip and toolbar around it.
    private static func webArea(in window: AXUIElement) -> AXUIElement? {
        var queue = [window], seen = 0
        while !queue.isEmpty, seen < 2_000 {
            let element = queue.removeFirst()
            seen += 1
            if value(element, kAXRoleAttribute) == "AXWebArea" { return element }
            queue += children(element)
        }
        return nil
    }

    /// The first time, a Chromium app can take a few seconds to build the page tree.
    private static func waitForWebArea(in window: AXUIElement) async -> AXUIElement? {
        for _ in 0..<30 {
            if let area = webArea(in: window) { return area }
            try? await Task.sleep(for: .milliseconds(100))
        }
        return nil
    }

    /// Chrome, Edge, Brave, Arc and Electron apps all ship a "Helper (Renderer)" app inside.
    static func isChromium(_ app: NSRunningApplication) -> Bool {
        guard let frameworks = app.bundleURL?.appending(path: "Contents/Frameworks"),
              let items = FileManager.default.enumerator(at: frameworks, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        else { return false }
        for case let url as URL in items {
            if url.lastPathComponent.hasSuffix("Helper (Renderer).app") { return true }
            if url.pathExtension == "app" || items.level > 5 { items.skipDescendants() }
        }
        return false
    }

    // MARK: Attributes

    /// An element that can be told apart from others. Chrome reaches some, like its toolbar, by more than one path.
    struct Element: Hashable, @unchecked Sendable {
        let element: AXUIElement

        static func == (a: Element, b: Element) -> Bool { CFEqual(a.element, b.element) }
        func hash(into hasher: inout Hasher) { hasher.combine(CFHash(element)) }
    }

    struct Attributes {
        var role = "", subrole: String?, value: String?, title: String?, description: String?
        var frame = CGRect.null
        var children: [AXUIElement] = []
        var isEnabled = true

        var isSecure: Bool { subrole == kAXSecureTextFieldSubrole }
    }

    private static let wanted = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute,
        "AXFrame", kAXChildrenAttribute, kAXEnabledAttribute,
    ]

    /// One round trip to the app per element instead of one per attribute.
    static func attributes(of element: AXUIElement) -> Attributes {
        var values: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, wanted as CFArray, [], &values) == .success,
              let list = values as? [AnyObject], list.count == wanted.count
        else { return Attributes() }
        var frame = CGRect.null
        if CFGetTypeID(list[5]) == AXValueGetTypeID() {
            AXValueGetValue(list[5] as! AXValue, .cgRect, &frame)
        }
        return Attributes(
            role: list[0] as? String ?? "",
            subrole: list[1] as? String,
            value: list[2] as? String,
            title: list[3] as? String,
            description: list[4] as? String,
            frame: frame,
            children: list[6] as? [AXUIElement] ?? [],
            isEnabled: list[7] as? Bool ?? true
        )
    }

    static func children(_ element: AXUIElement) -> [AXUIElement] {
        value(element, kAXChildrenAttribute) ?? []
    }

    static func value<T>(_ element: AXUIElement, _ attribute: String) -> T? {
        var result: AnyObject?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &result) == .success else { return nil }
        return result as? T
    }
}
