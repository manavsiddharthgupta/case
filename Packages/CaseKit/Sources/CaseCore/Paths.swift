import Foundation

public enum Paths {
    /// "Case Next" while the rebuild runs beside the old app, which uses "Case".
    public static let support = URL.applicationSupportDirectory.appending(path: "Case Next", directoryHint: .isDirectory)

    /// Claude runs from here, outside any project, so no CLAUDE.md or folder-scoped add-ons load.
    public static let agent = support.appending(path: "agent", directoryHint: .isDirectory)
}
