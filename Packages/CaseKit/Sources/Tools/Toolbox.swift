import Brain
import Capture
import CaseCore
import Foundation
import Hands
import Notes
import Reminders

/// Every tool Claude can call, and how each call is shown as a step in the notch.
public enum Toolbox {
    public static func tools(notes: NotesStore?, places: FilePlaces? = nil, reminders: ReminderBook?, confirm: @escaping Confirm) -> [Tool] {
        let tools = [AppTools.all, FileTools.all, BrowserTools.all, ControlTools.all, MessageTools.all].flatMap { $0(confirm) } + PageTools.all
        let memory = (notes.map { NoteTools.all(notes: $0, places: places) } ?? []) + ReminderTools.all(book: reminders, confirm: confirm)
        return (tools + memory).map(recorded)
    }

    /// What's on the user's screen, in their messages and in their notes stays out of the log; only its length is kept.
    private static let unloggedReplies: Set = [
        "read_page", "read_messages", "list_controls", "search_notes", "day", "records", "remove_note", "list_reminders", "finish_reminder",
        "read_file", "noted_files", "read_noted_file", "add_up", "menu", "look",
    ]
    /// Replies that repeat what the user's fields hold, even when they fail ("it shows India"), and clicks, which
    /// can name a chat or a person ("Clicked Riya's chat").
    private static let privateReplies: Set = ["fill", "click"]
    private static let unloggedInputs = [
        "send_message": "text", "fill": "value", "click": "name", "add_note": "text", "add_reminder": "text", "add_smart_reminder": "text",
        "add_up": "items", "press_keys": "text",
    ]

    /// Each call goes into the activity log with its input and the start of its reply.
    private static func recorded(_ tool: Tool) -> Tool {
        var recorded = tool
        recorded.run = { input in
            let result = await tool.run(input)
            let reply = unloggedReplies.contains(tool.name) && !result.isError || privateReplies.contains(tool.name)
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
        case "look": input["app"]?.string.map { "Seeing \($0)" } ?? "Seeing your screen"
        case "click": controlLabel(input).map { "Clicking \($0)" } ?? "Clicking"
        case "fill": fillLabel(input)
        case "press_keys":
            input["text"] != nil && input["keys"] == nil ? "Typing" : "Pressing " + KeysLabel.spoken(input["keys"]?.string ?? "keys")
        case "menu": menuLabel(input)
        case "scroll": scrollLabel(input)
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

    /// The name of the control a click or fill is about: from the last list ("Submit application"), or what Claude
    /// says is at the spot it clicks ("Riya's chat").
    private static func controlLabel(_ input: JSON) -> String? {
        let label = input["number"]?.int.flatMap(Control.label(of:)) ?? input["name"]?.string
        return label.flatMap { $0.isEmpty ? nil : $0 }
    }

    /// "Using File › Export…", or "Looking at the menus".
    private static func menuLabel(_ input: JSON) -> String {
        let path = ControlTools.menuPath(input["path"]?.string ?? "")
        return path.isEmpty ? "Looking at the menus" : "Using " + Control.written(path)
    }

    /// "Scrolling down", "Scrolling to the top".
    private static func scrollLabel(_ input: JSON) -> String {
        switch input["direction"]?.string.flatMap(Control.ScrollDirection.init) {
        case .top: "Scrolling to the top"
        case .bottom: "Scrolling to the bottom"
        case .up: "Scrolling up"
        case .down, nil: "Scrolling down"
        }
    }

    /// "Typing in Full name", "Choosing India", "Setting Date of birth". What's typed isn't shown.
    private static func fillLabel(_ input: JSON) -> String {
        let label = controlLabel(input)
        return switch input["number"]?.int.flatMap(Control.kind(of:)) {
        case .dropdown: "Choosing " + (input["value"]?.string ?? label ?? "an option")
        case .date: "Setting " + (label ?? "the date")
        default: label.map { "Typing in \($0)" } ?? "Typing"
        }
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

/// Keys as people say them in the notch: "Return", "⌘S", "Tab Tab".
enum KeysLabel {
    private static let symbols = ["ctrl": "⌃", "option": "⌥", "shift": "⇧", "cmd": "⌘"]

    static func spoken(_ keys: String) -> String {
        keys.split(separator: " ").map { word in
            guard let combo = KeyCombo(String(word)) else { return String(word) }
            let key = combo.key.count == 1 ? combo.key.uppercased() : combo.key.capitalized
            return combo.modifiers.compactMap { symbols[$0] }.joined() + key
        }.joined(separator: " ")
    }
}
