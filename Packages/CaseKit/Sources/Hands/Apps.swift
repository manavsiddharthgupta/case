import AppKit
import ApplicationServices

public enum Apps {
    public enum Quit: Equatable {
        case quit(String)
        case stillOpen(String)
        case notRunning
    }

    private static let folders = [
        "/Applications", "/Applications/Utilities", "/System/Applications", "/System/Applications/Utilities",
        URL.homeDirectory.appending(path: "Applications").path,
    ]

    public static func find(_ name: String) -> URL? {
        let wanted = simplified(name)
        guard !wanted.isEmpty else { return nil }
        let apps = folders.flatMap { folder in
            ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? [])
                .filter { $0.hasSuffix(".app") }
                .map { (url: URL(filePath: folder).appending(path: $0), name: simplified($0)) }
        }
        let shortest = { (matches: [(url: URL, name: String)]) in matches.min { $0.name.count < $1.name.count }?.url }
        return apps.first { $0.name == wanted }?.url
            ?? shortest(apps.filter { $0.name.hasPrefix(wanted) })
            ?? (wanted.count >= 3 ? shortest(apps.filter { $0.name.contains(wanted) }) : nil)
    }

    /// Asked on the main thread: off it, the list of running apps can be out of date or empty.
    @MainActor
    public static func running(_ name: String) -> NSRunningApplication? {
        let wanted = simplified(name)
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        return apps.first { simplified($0.localizedName ?? "") == wanted }
            ?? apps.first { simplified($0.localizedName ?? "").hasPrefix(wanted) }
            ?? (wanted.count >= 3 ? apps.first { simplified($0.localizedName ?? "").contains(wanted) } : nil)
    }

    @discardableResult
    public static func open(_ url: URL) async throws -> String {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let app = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
        return app.localizedName ?? url.deletingPathExtension().lastPathComponent
    }

    /// An installed app's bundle ID and its name as the Mac shows it, for watching when it opens.
    public static func identity(of name: String) -> (bundleID: String, name: String)? {
        guard let url = find(name), let bundleID = Bundle(url: url)?.bundleIdentifier else { return nil }
        let name = FileManager.default.displayName(atPath: url.path)
        return (bundleID, name.hasSuffix(".app") ? String(name.dropLast(4)) : name)
    }

    /// The same as Quit in the app's menu, so it can still ask to save.
    public static func quit(_ app: NSRunningApplication) async -> Quit {
        let name = app.localizedName ?? "The app"
        app.terminate()
        for _ in 0..<25 where !app.isTerminated {
            try? await Task.sleep(for: .milliseconds(200))
        }
        return app.isTerminated ? .quit(name) : .stillOpen(name)
    }

    /// The app the user is in and its window's title, like "Google Chrome — IndiGo booking". Nil when Case is in front.
    public static func frontWindow() async -> String? {
        guard let app = await MainActor.run(body: { NSWorkspace.shared.frontmostApplication }), app != .current else { return nil }
        let name = app.localizedName ?? ""
        let root = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.5)
        let window: AXUIElement? = Accessibility.value(root, kAXFocusedWindowAttribute)
        let title: String = window.flatMap { Accessibility.value($0, kAXTitleAttribute) } ?? ""
        return title.isEmpty ? name : "\(name) — \(title)"
    }

    private static func simplified(_ name: String) -> String {
        name.lowercased().replacing(".app", with: "").filter { $0.isLetter || $0.isNumber }
    }
}
