import Foundation

public enum Paths {
    /// "Case Next" while the rebuild runs beside the old app, which uses "Case". A debug build can be pointed
    /// at another folder with CASE_SUPPORT, to try it on made-up notes.
    public static let support = override("CASE_SUPPORT") ?? URL.applicationSupportDirectory.appending(path: "Case Next", directoryHint: .isDirectory)

    /// Where Capture looks for new files. CASE_DOWNLOADS points a debug build at a test folder.
    public static let downloads = override("CASE_DOWNLOADS") ?? URL.downloadsDirectory

    /// Claude runs from here, outside any project, so no CLAUDE.md or folder-scoped add-ons load.
    public static let agent = support.appending(path: "agent", directoryHint: .isDirectory)

    /// The daily notes, one Markdown file a day. The index next to it is rebuilt from them.
    public static let notes = support.appending(path: "notes", directoryHint: .isDirectory)
    public static let notesIndex = support.appending(path: "notes.sqlite")
    /// Smart reminders waiting in Case. Plain ones live in Apple's Reminders.
    public static let reminders = support.appending(path: "reminders.json")
    /// Which files in Downloads Case has read, and what came of each.
    public static let capture = support.appending(path: "capture.json")
    /// A bookmark and a fingerprint for each noted file, to find it again after it's moved or renamed.
    public static let filePlaces = support.appending(path: "noted-files.json")
    /// Each meeting's transcript, a folder each, with its audio only until its notes are written.
    public static let meetings = support.appending(path: "meetings", directoryHint: .isDirectory)
    /// The questions under a fresh chat's box, kept with the notes they were written from.
    public static let noteQuestions = support.appending(path: "note-questions.json")
    /// What Case always knows about the user, learned in onboarding: name, work, people, apps.
    public static let aboutYou = support.appending(path: "about-you.md")
    /// Downloaded AI models, one folder each.
    public static let models = support.appending(path: "models", directoryHint: .isDirectory)
    /// The models that tell a meeting's speakers apart, downloaded the first time they're needed.
    public static let speakerModels = models.appending(path: "speakers", directoryHint: .isDirectory)

    private static func override(_ name: String) -> URL? {
        #if DEBUG
        ProcessInfo.processInfo.environment[name].map { URL(filePath: $0, directoryHint: .isDirectory) }
        #else
        nil
        #endif
    }
}
