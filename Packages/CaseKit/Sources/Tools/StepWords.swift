import CaseCore
import Foundation
import Hands

// How a step reads once it's done, for the answer's line per app: "Searched “Mysuru train”", or "searched 3 times" for
// several alike. Step labels, how it reads while it runs, are in Toolbox.label.
extension Toolbox {
    // The app a step worked in. Steps on the screen are in the app they name, or, left out, the app in front when they
    // start (frontApp); a step with no app shows as "Your Mac".
    public static func app(for name: String, input: JSON = [:], frontApp: String? = nil) -> String? {
        if actsOnScreen(name) { return (input["app"]?.string ?? frontApp).map(shownName) }
        return switch name {
        case "Agent": helperName(input)
        case "WebSearch", "WebFetch": "Web"
        case "read_whatsapp", "send_whatsapp": "WhatsApp"
        case "read_messages", "send_message": "Messages"
        case "browser_tabs", "open_url": "Chrome"
        case "search_notes", "add_note", "remove_note", "move_notes", "day", "create_project", "rename_project", "delete_project": "Notes"
        case "add_reminder", "list_reminders", "finish_reminder": "Reminders"
        case "find_meetings", "read_meeting": "Meetings"
        case "find_files", "open_file", "read_file": "Files"
        case "open_app", "close_app": input["name"]?.string.map(shownName)
        default: nil
        }
    }

    // What a helper's line is called: Research, or Computer for the one that uses apps.
    static func helperName(_ input: JSON) -> String {
        switch input["subagent_type"]?.string {
        case Toolbox.research.name: "Research"
        case Toolbox.computer.name: "Computer"
        default: "Helper"
        }
    }

    // The sites a step reads directly, like the page a helper fetched.
    public static func sites(for name: String, input: JSON) -> [String]? {
        guard name == "WebFetch", let host = input["url"]?.string.flatMap({ URL(string: $0)?.host() }) else { return nil }
        return [host.hasPrefix("www.") ? String(host.dropFirst(4)) : host]
    }

    static func actsOnScreen(_ name: String) -> Bool {
        ["list_controls", "look", "click", "fill", "press_keys", "menu", "scroll", "read_page", "screenshot", "record_screen"].contains(name)
    }

    // One name per app, so its steps share a line: "Google Chrome" and "chrome" are both Chrome.
    static func shownName(_ app: String) -> String {
        let app = app.trimmingCharacters(in: .whitespacesAndNewlines)
        return app.lowercased().contains("chrome") ? "Chrome" : app
    }

    // A step saved before steps had their app, done-words or count gets what it's missing when its chat opens again.
    public static func filled(_ step: Step) -> Step {
        var step = step
        step.inner = step.inner?.map(filled)
        guard !step.name.isEmpty, step.name != "approval" else { return step }
        step.app = step.app ?? app(for: step.name, input: step.input)
        step.summary = step.summary ?? summary(for: step.name, input: step.input)
        step.count = step.count ?? count(for: step.name)
        return step
    }

    // Nil for a tool Case doesn't know, like one from an older Case: its own label says it better.
    public static func summary(for name: String, input: JSON) -> String? {
        let app = input["name"]?.string ?? "the app"
        let file = input["path"]?.string.map { URL(filePath: $0).lastPathComponent } ?? "the file"
        return switch name {
        case "WebSearch": input["query"]?.string.map { "Searched \u{201C}\($0)\u{201D}" } ?? "Searched the web"
        case "WebFetch": "Read " + (sites(for: name, input: input)?.first ?? "a page")
        case "Agent": input["description"]?.string ?? "Worked on it"
        case "system_info": "Checked your Mac"
        case "open_app": "Opened \(app)"
        case "close_app": "Quit \(app)"
        case "open_url": "Opened \(input["url"]?.string.flatMap { URL(string: $0)?.host() } ?? "the link")"
        case "find_files": findSummary(input)
        case "open_file": "Opened \(file)"
        case "read_file": "Read \(file)"
        // The group's line names the app already, so the step needn't.
        case "read_page": input["app"] == nil ? "Read your screen" : "Read the page"
        case "browser_tabs": tabsSummary(input)
        case "read_messages": input["person"]?.string.map { "Read messages with \($0)" } ?? "Read your messages"
        case "send_message": "Sent to \(input["to"]?.string ?? "them")"
        case "read_whatsapp": input["person"]?.string.map { "Read WhatsApp with \(WhatsAppNames.shown($0))" } ?? "Read your WhatsApp"
        case "send_whatsapp": "Sent to \(input["to"]?.string.map(WhatsAppNames.shown) ?? "them")"
        case "list_controls", "look": input["app"] == nil ? "Looked at your screen" : "Looked at the window"
        case "screenshot": "Took a screenshot of " + CaptureTools.label(input)
        case "record_screen": "Recorded " + CaptureTools.label(input)
        case "click": controlLabel(input).map { "Clicked \($0)" } ?? "Clicked"
        case "fill": fillSummary(input)
        case "press_keys": input["text"] != nil && input["keys"] == nil ? "Typed" : "Pressed " + KeysLabel.spoken(input["keys"]?.string ?? "keys")
        case "menu": menuSummary(input)
        case "scroll": scrollSummary(input)
        case "add_note": "Saved a note"
        case "remove_note": "Removed a note"
        case "create_project": input["name"]?.string.map { "Made the project \($0)" } ?? "Made a project"
        case "rename_project": input["to"]?.string.map { "Renamed the project to \($0)" } ?? "Renamed a project"
        case "delete_project": input["name"]?.string.map { "Deleted the project \($0)" } ?? "Deleted a project"
        case "move_notes": "Moved notes"
        case "search_notes": "Searched your notes"
        case "day": "Read your notes"
        case "add_reminder": "Set a reminder"
        case "list_reminders": "Checked your reminders"
        case "finish_reminder": "Updated a reminder"
        case "find_meetings": "Looked through your meetings"
        case "read_meeting": "Read a meeting's notes"
        default: nil
        }
    }

    // How steps of one kind are counted on a line of several: "2 searches", "read 3 chats, sent 1 message".
    public static func count(for name: String) -> Step.Count {
        switch name {
        case "WebSearch", "find_files", "search_notes": Step.Count(one: "%d search", many: "%d searches")
        case "read_file": Step.Count(one: "read %d file", many: "read %d files")
        case "read_page", "WebFetch": Step.Count(one: "read %d page", many: "read %d pages")
        case "read_messages", "read_whatsapp": Step.Count(one: "read %d chat", many: "read %d chats")
        case "send_message", "send_whatsapp": Step.Count(one: "sent %d message", many: "sent %d messages", failed: "%d didn't send")
        case "click": Step.Count(one: "%d click", many: "%d clicks")
        case "fill", "press_keys": Step.Count(one: "typed in %d place", many: "typed in %d places")
        case "scroll": Step.Count(one: "scrolled %d time", many: "scrolled %d times")
        case "add_note": Step.Count(one: "saved %d note", many: "saved %d notes")
        case "add_reminder": Step.Count(one: "set %d reminder", many: "set %d reminders")
        case "read_meeting": Step.Count(one: "read %d meeting", many: "read %d meetings")
        case "open_url": Step.Count(one: "opened %d page", many: "opened %d pages")
        case "open_app": Step.Count(one: "opened %d app", many: "opened %d apps")
        case "open_file": Step.Count(one: "opened %d file", many: "opened %d files")
        default: Step.Count(one: "%d step", many: "%d steps")
        }
    }

    // Something a step made that's worth seeing in the answer: the reminder it set or the note it saved.
    public static func card(for name: String, input: JSON, calendar: Calendar = .current) -> Step.Card? {
        guard let text = input["text"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        switch name {
        case "add_reminder":
            let due = input["at"]?.string.flatMap { ReminderTools.time($0, calendar: calendar) }
            let when = due?.formatted(Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).weekday(.abbreviated).day()
                .month(.abbreviated).hour().minute())
            return Step.Card(.reminder, title: text, detail: when ?? "Reminders")
        case "add_note":
            return Step.Card(.note, title: text, detail: input["project"]?.string ?? "Notes")
        default:
            return nil
        }
    }

    private static func findSummary(_ input: JSON) -> String {
        if let words = input["words"]?.string?.trimmingCharacters(in: .whitespaces), !words.isEmpty { return "Searched for \u{201C}\(words)\u{201D}" }
        if let folder = input["folder"]?.string { return "Looked in \(URL(filePath: folder).lastPathComponent)" }
        return "Searched your files"
    }

    private static func menuSummary(_ input: JSON) -> String {
        let path = ControlTools.menuPath(input["path"]?.string ?? "")
        return path.isEmpty ? "Looked at the menus" : "Used " + Control.written(path)
    }

    private static func scrollSummary(_ input: JSON) -> String {
        switch input["direction"]?.string.flatMap(Control.ScrollDirection.init) {
        case .top: "Scrolled to the top"
        case .bottom: "Scrolled to the bottom"
        case .up: "Scrolled up"
        case .down, nil: "Scrolled down"
        }
    }

    private static func tabsSummary(_ input: JSON) -> String {
        let count = input["tabs"]?.array?.count ?? 0
        return switch input["action"]?.string {
        case "show": "Switched tabs"
        case "close": count > 1 ? "Closed \(count) tabs" : "Closed a tab"
        default: "Looked at your tabs"
        }
    }

    private static func fillSummary(_ input: JSON) -> String {
        let label = controlLabel(input)
        return switch input["number"]?.int.flatMap(Control.kind(of:)) {
        case .dropdown: "Chose " + (input["value"]?.string ?? label ?? "an option")
        case .date: "Set " + (label ?? "the date")
        default: label.map { "Typed in \($0)" } ?? "Typed"
        }
    }
}
