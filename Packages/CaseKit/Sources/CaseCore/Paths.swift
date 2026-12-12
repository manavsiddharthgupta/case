import Foundation

public enum Paths {
    public static let support = override("CASE_SUPPORT") ?? URL.applicationSupportDirectory.appending(path: "Case Next", directoryHint: .isDirectory)

    public static let agent = support.appending(path: "agent", directoryHint: .isDirectory)

    public static let notes = support.appending(path: "notes", directoryHint: .isDirectory)
    public static let notesIndex = support.appending(path: "notes.sqlite")
    public static let meetings = support.appending(path: "meetings", directoryHint: .isDirectory)
    public static let chats = support.appending(path: "chats", directoryHint: .isDirectory)
    public static let noteQuestions = support.appending(path: "note-questions.json")
    public static let knows = support.appending(path: "knows", directoryHint: .isDirectory)
    public static let aboutYou = knows.appending(path: "you.md")
    public static let people = knows.appending(path: "people.json")
    public static let appNotes = knows.appending(path: "apps", directoryHint: .isDirectory)
    public static let forgottenPeople = knows.appending(path: "forgotten.json")
    public static let vocabulary = support.appending(path: "vocabulary.json")
    public static let models = support.appending(path: "models", directoryHint: .isDirectory)
    public static let speakerModels = models.appending(path: "speakers", directoryHint: .isDirectory)
    public static let whatsApp = support.appending(path: "whatsapp", directoryHint: .isDirectory)

    private static func override(_ name: String) -> URL? {
        #if DEBUG
        ProcessInfo.processInfo.environment[name].map { URL(filePath: $0, directoryHint: .isDirectory) }
        #else
        nil
        #endif
    }
}
