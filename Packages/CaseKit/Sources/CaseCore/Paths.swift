import Foundation

public enum Paths {
    /// "Case Next" while the rebuild runs beside the old app, which uses "Case".
    public static let support = URL.applicationSupportDirectory.appending(path: "Case Next", directoryHint: .isDirectory)

    /// Claude runs from here, outside any project, so no CLAUDE.md or folder-scoped add-ons load.
    public static let agent = support.appending(path: "agent", directoryHint: .isDirectory)

    /// The daily notes, one Markdown file a day. The index next to it is rebuilt from them.
    public static let notes = support.appending(path: "notes", directoryHint: .isDirectory)
    public static let notesIndex = support.appending(path: "notes.sqlite")
    /// Smart reminders waiting in Case. Plain ones live in Apple's Reminders.
    public static let reminders = support.appending(path: "reminders.json")
    /// Downloaded AI models, one folder each.
    public static let models = support.appending(path: "models", directoryHint: .isDirectory)
}
