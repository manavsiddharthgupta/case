import AppKit
import Brain
import CaseCore
import Hands
import Safety

enum AppTools {
    static let all = [systemInfo, openApp, openURL, closeApp]

    private static let systemInfo = Tool(
        name: "mac_info",
        description: "This Mac's date and time, model, chip, memory, battery, free storage, macOS version and open apps. Use "
            + "it for questions about the Mac itself, like \"how much space is left\"."
    ) { _ in
        Tool.Result(SystemInfo.summary())
    }

    private static let openApp = Tool(
        name: "apps_open",
        description: "Opens an installed app by name and brings it to the front, like \"Spotify\" or \"Notes\". Use it to "
            + "start or switch to an app; to do something inside one, hand that to the computer helper.",
        schema: Toolbox.schema(["name": ["type": "string"]])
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
        name: "browser_open",
        description: "Opens a web address in the default browser, or an app link like spotify:search:jazz or slack://open. Use "
            + "it to show the user a page; to find out what a page says, look it up instead.",
        schema: Toolbox.schema(["url": ["type": "string"]])
    ) { input in
        switch LinkPolicy.check(input["url"]?.string ?? "") {
        case .open(let url):
            NSWorkspace.shared.open(url)
            return Tool.Result("Opened \(url.absoluteString).")
        case .refuse(let reason):
            return .error(reason)
        }
    }

    private static let closeApp = Tool(
        name: "apps_quit",
        description: "Quits an app by name, like choosing Quit from its menu. An app with unsaved work asks the user to save "
            + "first.",
        schema: Toolbox.schema(["name": ["type": "string"]])
    ) { input in
        let name = input["name"]?.string ?? ""
        guard let app = await Apps.running(name) else { return Tool.Result("\(name) isn't open.") }
        return switch await Apps.quit(app) {
        case .quit(let name): Tool.Result("Quit \(name).")
        case .stillOpen(let name): Tool.Result(stillOpen(name))
        case .notRunning: Tool.Result("\(name) isn't open.")
        }
    }

    static func stillOpen(_ name: String) -> String {
        "\(name) didn't quit. Look at its window to see why. If it's asking to save, leave that to the user and tell "
            + "them. If something else is open, like a panel, a viewer or a menu, close it (Esc often does), then use "
            + "apps_quit again."
    }
}
