import Brain
import CaseCore
import Foundation
import Notes
import Reminders

/// Every tool Claude can call, and how each call is shown as a step in the notch.
public enum Toolbox {
    public static func tools(notes: NotesStore?, reminders: ReminderBook?, confirm: @escaping Confirm) -> [Tool] {
        let tools = [AppTools.all, FileTools.all, BrowserTools.all, ScreenTools.all, MessageTools.all].flatMap { $0(confirm) }
        let memory = (notes.map { NoteTools.all(notes: $0) } ?? []) + ReminderTools.all(book: reminders, confirm: confirm)
        return (tools + memory).map(recorded)
    }

    /// What's on the user's screen, in their messages and in their notes stays out of the log; only its length is kept.
    private static let unloggedReplies: Set = [
        "read_page", "read_messages", "list_controls", "search_notes", "day", "records", "remove_note", "list_reminders", "finish_reminder",
        "read_file", "noted_files", "read_noted_file", "add_up",
    ]
    private static let unloggedInputs = [
        "send_message": "text", "type_text": "text", "add_note": "text", "add_reminder": "text", "add_smart_reminder": "text",
        "add_up": "items",
    ]

    /// Each call goes into the activity log with its input and the start of its reply.
    private static func recorded(_ tool: Tool) -> Tool {
        var recorded = tool
        recorded.run = { input in
            let result = await tool.run(input)
            let reply = unloggedReplies.contains(tool.name) && !result.isError
                ? "(\(result.text.count) characters, not kept)"
                : String(result.text.prefix(400))
            var logged = input.object ?? [:]
            if let key = unloggedInputs[tool.name], let value = logged[key] {
                logged[key] = .string(value.string.map { "(\($0.count) characters, not kept)" } ?? "(not kept)")
            }
            ActivityLog.record("tool", [
                "name": .string(tool.name), "input": .object(logged), "reply": .string(reply), "failed": .bool(result.isError),
            ])
            return result
        }
        return recorded
    }

    public static func label(for name: String, input: JSON) -> String {
        let app = input["name"]?.string ?? "the app"
        let file = input["path"]?.string.map { URL(filePath: $0).lastPathComponent } ?? "the file"
        return switch name {
        case "WebSearch": "Searching the web"
        case "system_info": "Checking your Mac"
        case "open_app": "Opening \(app)"
        case "close_app": "Quitting \(app)"
        case "open_url": "Opening \(input["url"]?.string.flatMap { URL(string: $0)?.host() } ?? "the link")"
        case "find_files": searchLabel(input)
        case "open_file": "Opening \(file)"
        case "read_file": "Reading \(file)"
        case "read_page": input["app"]?.string.map { "Reading \($0)" } ?? "Reading your screen"
        case "browser_tabs": tabsLabel(input)
        case "read_messages": input["person"]?.string.map { "Reading messages with \($0)" } ?? "Reading your messages"
        case "send_message": "Sending to \(input["to"]?.string ?? "them")"
        case "list_controls": input["app"]?.string.map { "Looking at \($0)" } ?? "Looking at your screen"
        case "click": "Clicking"
        case "type_text": "Typing"
        case "add_note": "Saving a note"
        case "remove_note": "Removing a note"
        case "search_notes": "Searching your notes"
        case "day": "Reading your notes"
        case "records": "Checking your records"
        case "add_reminder", "add_smart_reminder": "Setting a reminder"
        case "list_reminders": "Checking your reminders"
        case "finish_reminder": "Updating a reminder"
        default: "Working"
        }
    }

    /// The words, so a second try reads differently from the first: Searching for "resume", then "CV".
    private static func searchLabel(_ input: JSON) -> String {
        if let words = input["words"]?.string?.trimmingCharacters(in: .whitespaces), !words.isEmpty {
            return "Searching for \u{201C}\(words)\u{201D}"
        }
        if let folder = input["folder"]?.string { return "Looking in \(URL(filePath: folder).lastPathComponent)" }
        return "Searching your files"
    }

    private static func tabsLabel(_ input: JSON) -> String {
        let count = input["tabs"]?.array?.count ?? 0
        return switch input["action"]?.string {
        case "show": "Switching tabs"
        case "close": count > 1 ? "Closing \(count) tabs" : "Closing a tab"
        default: "Looking at your tabs"
        }
    }

    /// A JSON schema for a tool's input. Properties are required unless listed in `optional`.
    static func schema(_ properties: [String: JSON], optional: Set<String> = []) -> JSON {
        let required = properties.keys.filter { !optional.contains($0) }.sorted()
        return ["type": "object", "properties": .object(properties), "required": .array(required.map(JSON.string))]
    }
}
