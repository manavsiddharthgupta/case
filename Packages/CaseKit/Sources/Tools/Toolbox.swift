import AppKit
import Brain
import CaseCore
import Hands
import Safety

public enum Toolbox {
    public static func tools(confirm: @escaping Confirm) -> [Tool] {
        [systemInfo, openApp, openURL, closeApp(confirm: confirm)]
    }

    public static func label(for name: String, input: JSON) -> String {
        let app = input["name"]?.string ?? "the app"
        return switch name {
        case "WebSearch": "Searching the web"
        case "system_info": "Checking your Mac"
        case "open_app": "Opening \(app)"
        case "close_app": "Quitting \(app)"
        case "open_url": "Opening \(input["url"]?.string.flatMap { URL(string: $0)?.host() } ?? "the link")"
        default: "Working"
        }
    }

    private static func schema(_ properties: [String: JSON]) -> JSON {
        ["type": "object", "properties": .object(properties), "required": .array(properties.keys.sorted().map(JSON.string))]
    }

    private static let systemInfo = Tool(
        name: "system_info",
        description: "The date and time, this Mac's model, chip, memory, battery, free storage, macOS version and open apps."
    ) { _ in
        Tool.Result(SystemInfo.summary())
    }

    private static let openApp = Tool(
        name: "open_app",
        description: "Opens an installed app by name, like Spotify or Notes, and brings it to the front.",
        schema: schema(["name": ["type": "string"]])
    ) { input in
        let name = input["name"]?.string ?? ""
        guard let url = Apps.find(name) else { return .error("No app called \"\(name)\" is installed.") }
        do {
            return Tool.Result("Opened \(try await Apps.open(url)).")
        } catch {
            return .error("Couldn't open \(name): \(error.localizedDescription)")
        }
    }

    private static let openURL = Tool(
        name: "open_url",
        description: "Opens a web page in the default browser, or an app link like spotify:search:jazz or slack://open.",
        schema: schema(["url": ["type": "string"]])
    ) { input in
        switch LinkPolicy.check(input["url"]?.string ?? "") {
        case .open(let url):
            NSWorkspace.shared.open(url)
            return Tool.Result("Opened \(url.absoluteString).")
        case .refuse(let reason):
            return .error(reason)
        }
    }

    private static func closeApp(confirm: @escaping Confirm) -> Tool {
        Tool(
            name: "close_app",
            description: "Quits an app by name, like choosing Quit from its menu. The user is asked first. "
                + "An app with unsaved work may ask them to save.",
            schema: schema(["name": ["type": "string"]])
        ) { input in
            let name = input["name"]?.string ?? ""
            guard let app = Apps.running(name) else { return Tool.Result("\(name) isn't open.") }
            let appName = app.localizedName ?? name
            guard await confirm(Confirmation(title: "Quit \(appName)?", action: "Quit")) else {
                return .error("The user said no, so \(appName) is still open.")
            }
            return switch await Apps.quit(app) {
            case .quit(let name): Tool.Result("Quit \(name).")
            case .stillOpen(let name): Tool.Result("\(name) is still open. It may be asking the user to save; leave that to them.")
            case .notRunning: Tool.Result("\(name) isn't open.")
            }
        }
    }
}
