import Foundation

public enum Paths {
    public static let support = override("CASE_SUPPORT") ?? URL.applicationSupportDirectory.appending(path: "Case Next", directoryHint: .isDirectory)

    public static let downloads = override("CASE_DOWNLOADS") ?? URL.downloadsDirectory

    public static let agent = support.appending(path: "agent", directoryHint: .isDirectory)

    public static let notes = support.appending(path: "notes", directoryHint: .isDirectory)
    public static let notesIndex = support.appending(path: "notes.sqlite")
    public static let reminders = support.appending(path: "reminders.json")
    public static let capture = support.appending(path: "capture.json")
    public static let filePlaces = support.appending(path: "noted-files.json")
    public static let meetings = support.appending(path: "meetings", directoryHint: .isDirectory)
    public static let noteQuestions = support.appending(path: "note-questions.json")
    public static let aboutYou = support.appending(path: "about-you.md")
    public static let vocabulary = support.appending(path: "vocabulary.json")
    public static let models = support.appending(path: "models", directoryHint: .isDirectory)
    /// Screenshots taken to the clipboard, saved so they can go to Claude with a question.
    public static let screenshots = support.appending(path: "screenshots", directoryHint: .isDirectory)
    public static let speakerModels = models.appending(path: "speakers", directoryHint: .isDirectory)

    private static func override(_ name: String) -> URL? {
        #if DEBUG
        ProcessInfo.processInfo.environment[name].map { URL(filePath: $0, directoryHint: .isDirectory) }
        #else
        nil
        #endif
    }
}
