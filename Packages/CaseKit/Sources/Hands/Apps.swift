import AppKit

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

    /// The same as Quit in the app's menu, so it can still ask to save.
    public static func quit(_ app: NSRunningApplication) async -> Quit {
        let name = app.localizedName ?? "The app"
        app.terminate()
        for _ in 0..<25 where !app.isTerminated {
            try? await Task.sleep(for: .milliseconds(200))
        }
        return app.isTerminated ? .quit(name) : .stillOpen(name)
    }

    private static func simplified(_ name: String) -> String {
        name.lowercased().replacing(".app", with: "").filter { $0.isLetter || $0.isNumber }
    }
}
