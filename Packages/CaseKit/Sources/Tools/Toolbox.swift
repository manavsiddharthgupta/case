import Brain
import Capture
import CaseCore
import Foundation
import Hands
import Meetings
import Notes
import Reminders
import Safety

/// Every tool Claude can call, and how each call is shown as a step in the notch.
public enum Toolbox {
    public static func tools(notes: NotesStore?, places: FilePlaces? = nil, reminders: ReminderBook?, meetings: MeetingStore? = nil,
                             confirm: @escaping Confirm) -> [Tool] {
        let tools = [AppTools.all, FileTools.all, BrowserTools.all, ControlTools.all, MessageTools.all].flatMap { $0(confirm) } + PageTools.all
        let memory = (notes.map { NoteTools.all(notes: $0, places: places) } ?? []) + ReminderTools.all(book: reminders, confirm: confirm)
            + (meetings.map(MeetingTools.all) ?? [])
        return (tools + memory).map(recorded)
    }

    /// Each call goes into the activity log in full, as part of the question being answered: everything sent and
    /// everything that came back, with passwords, card numbers and codes hidden. A picture is noted, not kept.
    private static func recorded(_ tool: Tool) -> Tool {
        var recorded = tool
        recorded.run = { input in
            let result = await tool.run(input)
            var details: [String: JSON] = [
                "name": .string(tool.name), "input": hidingSecrets(in: input),
                "reply": .string(Redaction.hidingAll(in: result.text)), "failed": .bool(result.isError),
            ]
            if let image = result.image { details["picture"] = .string("\(image.type), \(image.data.count) bytes, not kept") }
            ActivityLog.recordInCurrentTurn("tool", details)
            return result
        }
        return recorded
    }

    /// The same value with every string in it passed through `Redaction.hidingAll`.
    static func hidingSecrets(in value: JSON) -> JSON {
        switch value {
        case .string(let text): .string(Redaction.hidingAll(in: text))
        case .array(let items): .array(items.map(hidingSecrets))
        case .object(let object): .object(object.mapValues(hidingSecrets))
        default: value
        }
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
        case "find_meetings": "Looking through your meetings"
        case "read_meeting": "Reading a meeting's notes"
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
