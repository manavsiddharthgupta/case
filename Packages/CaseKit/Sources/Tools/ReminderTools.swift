import Brain
import CaseCore
import Foundation
import Hands
import Notes

enum ReminderTools {
    static var all: [Tool] {
        [add, list, finish()]
    }

    private static let timeInput: JSON = ["type": "string", "description": "Local date and time, like 2026-11-27 18:00. A date alone means 9:00."]

    private static let add = Tool(
        name: "reminders_add",
        description: "Sets a reminder at a time in Apple's Reminders, so it goes off even with the Mac asleep and shows on the "
            + "user's iPhone. For \"remind me about this\", put the page's address in url. For something to do that's "
            + "also worth remembering, notes_add with a todo keeps both.",
        schema: Toolbox.schema([
            "text": ["type": "string", "description": "What to do, short, like \"Call mom\"."],
            "at": timeInput,
            "repeat": ["type": "string", "enum": .array(AppleReminders.Repeat.allCases.map { .string($0.rawValue) })],
            "url": ["type": "string"],
        ], optional: ["repeat", "url"])
    ) { input in
        guard let text = input["text"]?.string, !text.isEmpty else { return .error("Say what to be reminded of.") }
        guard let due = input["at"]?.string.flatMap({ time($0, calendar: .current) }) else {
            return .error("Give the time like 2026-11-27 18:00.")
        }
        guard due > .now else { return .error("That time has already passed.") }
        let repeating = input["repeat"]?.string.flatMap(AppleReminders.Repeat.init)
        do {
            let item = try await AppleReminders.add(text, at: due, repeating: repeating, url: input["url"]?.string.flatMap(URL.init))
            return Tool.Result("Set for \(describe(due))\(repeating.map { ", repeating \($0.rawValue)" } ?? "") in Reminders [\(item.id)].")
        } catch {
            return .error(error.localizedDescription)
        }
    }

    private static let list = Tool(
        name: "reminders_list",
        description: "The user's reminders in Apple's Reminders that aren't done, each with its id.",
        schema: Toolbox.schema([:])
    ) { _ in
        do {
            let items = try await AppleReminders.upcoming()
            let lines = items.prefix(40).map { item in
                "- [\(item.id)] \(item.title)" + (item.due.map { " · \(describe($0))" } ?? "") + (item.isRepeating ? " (repeats)" : "")
            }
            return Tool.Result("In Reminders:\n" + (lines.isEmpty ? "(none)" : lines.joined(separator: "\n")))
        } catch {
            return .error(error.localizedDescription)
        }
    }

    private static func finish() -> Tool {
        Tool(
            name: "reminders_finish",
            description: "Marks a reminder done, or deletes it, by its id from reminders_list or a note.",
            schema: Toolbox.schema(["id": ["type": "string"], "action": ["type": "string", "enum": ["done", "delete"]]])
        ) { input in
            let id = input["id"]?.string ?? ""
            let deleting = input["action"]?.string == "delete"
            do {
                guard deleting else { return Tool.Result("Done: \(try await AppleReminders.complete(id).title)") }
                return Tool.Result("Deleted: \(try await AppleReminders.delete(id).title)")
            } catch {
                return .error(error.localizedDescription)
            }
        }
    }

    // MARK: Times

    static func time(_ text: String, calendar: Calendar) -> Date? {
        let parts = text.trimmingCharacters(in: .whitespaces).split { $0 == "T" || $0 == " " }
        guard let first = parts.first, let day = Day(first), parts.count <= 2 else { return nil }
        guard parts.count == 2 else { return day.at(hour: 9, in: calendar) }
        let clock = parts[1].split(separator: ":").compactMap { Int($0) }
        guard (2...3).contains(clock.count), (0..<24).contains(clock[0]), (0..<60).contains(clock[1]) else { return nil }
        return day.at(hour: clock[0], minute: clock[1], in: calendar)
    }

    private static func describe(_ date: Date) -> String {
        date.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute())
    }
}
