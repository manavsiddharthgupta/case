import Brain
import CaseCore
import Connections
import Foundation
import Hands
import Meetings
import Notes
import Safety

public enum Toolbox {
    // outcome hears what came of a step that has something to say, like a WhatsApp message sent, for the chat to show.
    public static func tools(notes: NotesStore?, meetings: MeetingStore? = nil, whatsApp: (any WhatsAppAccess)? = nil,
                             outcome: @escaping ReportOutcome = { _ in }, confirm: @escaping Confirm) -> [Tool] {
        let tools = AppTools.all + FileTools.all + BrowserTools.all + ControlTools.all(confirm: confirm) + MessageTools.all(confirm: confirm)
            + (whatsApp.map { WhatsAppTools.all(whatsApp: $0, outcome: outcome) } ?? []) + PageTools.all + CaptureTools.all
        let memory = (notes.map { NoteTools.all(notes: $0) } ?? []) + ReminderTools.all
            + (meetings.map(MeetingTools.all) ?? [])
        return (tools + memory).map(recorded)
    }

    private static func recorded(_ tool: Tool) -> Tool {
        var recorded = tool
        recorded.run = { input in
            let result = await tool.run(input)
            ActivityLog.recordInCurrentTurn("tool", logged(tool.name, input: input, result: result))
            return result
        }
        return recorded
    }

    // What the activity log keeps of a tool call. WhatsApp's messages are never written down, so what those tools
    // read and send stays out.
    static func logged(_ name: String, input: JSON, result: Tool.Result) -> [String: JSON] {
        let isPrivate = WhatsAppTools.names.contains(name)
        var details: [String: JSON] = [
            "name": .string(name), "input": isPrivate ? withoutMessages(input) : hidingSecrets(in: input),
            "reply": .string(isPrivate && !result.isError ? "(WhatsApp, not kept)" : Redaction.hidingAll(in: result.text)),
            "failed": .bool(result.isError),
        ]
        if let image = result.image { details["picture"] = .string("\(image.type), \(image.data.count) bytes, not kept") }
        return details
    }

    static func withoutMessages(_ input: JSON) -> JSON {
        guard case .object(var fields) = input else { return hidingSecrets(in: input) }
        if fields["text"] != nil { fields["text"] = "(not kept)" }
        return hidingSecrets(in: .object(fields))
    }

    // A tool call's input as the chat keeps it, with passwords, codes and ID numbers hidden.
    public static func kept(_ input: JSON) -> JSON { hidingSecrets(in: input) }

    static func hidingSecrets(in value: JSON) -> JSON {
        switch value {
        case .string(let text): .string(Redaction.hidingAll(in: text))
        case .array(let items): .array(items.map(hidingSecrets))
        case .object(let object): .object(object.mapValues(hidingSecrets))
        default: value
        }
    }

    // Disconnecting WhatsApp forgets the chat names its tools learned.
    public static func forgetWhatsAppNames() { WhatsAppNames.forget() }

    // The app a tool works in, for its step's line, like "WhatsApp · sent to Mom".
    public static func app(for name: String) -> String? {
        switch name {
        case "WebSearch": "Web"
        case "read_whatsapp", "send_whatsapp": "WhatsApp"
        case "read_messages", "send_message": "Messages"
        case "browser_tabs", "open_url": "Chrome"
        case "search_notes", "add_note", "remove_note", "move_notes", "day", "create_project", "rename_project", "delete_project": "Notes"
        case "add_reminder", "list_reminders", "finish_reminder": "Reminders"
        case "find_meetings", "read_meeting": "Meetings"
        case "find_files", "open_file", "read_file": "Files"
        default: nil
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
        case "read_whatsapp":
            input["person"]?.string.map { "Reading WhatsApp with \(WhatsAppNames.shown($0))" } ?? "Reading your WhatsApp"
        case "send_whatsapp": "Sending on WhatsApp to \(input["to"]?.string.map(WhatsAppNames.shown) ?? "them")"
        case "list_controls": input["app"]?.string.map { "Looking at \($0)" } ?? "Looking at your screen"
        case "look": input["app"]?.string.map { "Seeing \($0)" } ?? "Seeing your screen"
        case "screenshot": "Taking a screenshot of " + CaptureTools.label(input)
        case "record_screen": "Recording " + CaptureTools.label(input)
        case "click": controlLabel(input).map { "Clicking \($0)" } ?? "Clicking"
        case "fill": fillLabel(input)
        case "press_keys":
            input["text"] != nil && input["keys"] == nil ? "Typing" : "Pressing " + KeysLabel.spoken(input["keys"]?.string ?? "keys")
        case "menu": menuLabel(input)
        case "scroll": scrollLabel(input)
        case "add_note": "Saving a note"
        case "remove_note": "Removing a note"
        case "create_project": input["name"]?.string.map { "Making the project \($0)" } ?? "Making a project"
        case "rename_project": input["to"]?.string.map { "Renaming the project to \($0)" } ?? "Renaming a project"
        case "delete_project": input["name"]?.string.map { "Deleting the project \($0)" } ?? "Deleting a project"
        case "move_notes": "Moving notes"
        case "search_notes": "Searching your notes"
        case "day": "Reading your notes"
        case "add_reminder": "Setting a reminder"
        case "list_reminders": "Checking your reminders"
        case "finish_reminder": "Updating a reminder"
        case "find_meetings": "Looking through your meetings"
        case "read_meeting": "Reading a meeting's notes"
        default: "Working"
        }
    }

    private static func searchLabel(_ input: JSON) -> String {
        if let words = input["words"]?.string?.trimmingCharacters(in: .whitespaces), !words.isEmpty {
            return "Searching for \u{201C}\(words)\u{201D}"
        }
        if let folder = input["folder"]?.string { return "Looking in \(URL(filePath: folder).lastPathComponent)" }
        return "Searching your files"
    }

    private static func controlLabel(_ input: JSON) -> String? {
        let label = input["number"]?.int.flatMap(Control.label(of:)) ?? input["name"]?.string
        return label.flatMap { $0.isEmpty ? nil : $0 }
    }

    private static func menuLabel(_ input: JSON) -> String {
        let path = ControlTools.menuPath(input["path"]?.string ?? "")
        return path.isEmpty ? "Looking at the menus" : "Using " + Control.written(path)
    }

    private static func scrollLabel(_ input: JSON) -> String {
        switch input["direction"]?.string.flatMap(Control.ScrollDirection.init) {
        case .top: "Scrolling to the top"
        case .bottom: "Scrolling to the bottom"
        case .up: "Scrolling up"
        case .down, nil: "Scrolling down"
        }
    }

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

    static func schema(_ properties: [String: JSON], optional: Set<String> = []) -> JSON {
        let required = properties.keys.filter { !optional.contains($0) }.sorted()
        return ["type": "object", "properties": .object(properties), "required": .array(required.map(JSON.string))]
    }
}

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
