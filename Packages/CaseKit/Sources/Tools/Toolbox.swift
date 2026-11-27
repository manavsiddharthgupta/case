import Brain
import CaseCore
import Foundation

/// Every tool Claude can call, and how each call is shown as a step in the notch.
public enum Toolbox {
    public static func tools(confirm: @escaping Confirm) -> [Tool] {
        (AppTools.all(confirm: confirm) + FileTools.all(confirm: confirm)).map(recorded)
    }

    /// Each call goes into the activity log with its input and the start of its reply.
    private static func recorded(_ tool: Tool) -> Tool {
        var recorded = tool
        recorded.run = { input in
            let result = await tool.run(input)
            ActivityLog.record("tool", [
                "name": .string(tool.name), "input": input, "reply": .string(String(result.text.prefix(400))), "failed": .bool(result.isError),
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

    /// A JSON schema for a tool's input. Properties are required unless listed in `optional`.
    static func schema(_ properties: [String: JSON], optional: Set<String> = []) -> JSON {
        let required = properties.keys.filter { !optional.contains($0) }.sorted()
        return ["type": "object", "properties": .object(properties), "required": .array(required.map(JSON.string))]
    }
}
