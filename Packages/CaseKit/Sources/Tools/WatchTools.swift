import Brain
import Foundation
import Hands
import Reminders

/// Lets the user pick which apps Case watches for new messages.
enum WatchTools {
    static func all(_ watched: WatchedApps) -> [Tool] {
        [watch(watched)]
    }

    private static func watch(_ watched: WatchedApps) -> Tool {
        Tool(
            name: "watch_messages",
            description: "Watches apps in the background, like WhatsApp, Slack or Messages, and shows new messages in the notch "
                + "while the user is in another app. It notices the app's badge count, so it works for any app that shows one "
                + "on its Dock icon, and for Messages it also shows who wrote and what they said. watch and stop take app names; "
                + "list says which apps are watched.",
            schema: Toolbox.schema([
                "action": ["type": "string", "enum": ["watch", "stop", "list"]],
                "apps": ["type": "array", "items": ["type": "string"], "description": "For watch and stop: the apps' names."],
            ], optional: ["apps"])
        ) { input in
            let names = input["apps"]?.array?.compactMap(\.string).filter { !$0.isEmpty } ?? []
            switch input["action"]?.string {
            case "list":
                let apps = await watched.apps
                guard !apps.isEmpty else { return Tool.Result("No apps are watched.") }
                return Tool.Result(apps.map { "- \($0.name)" + ($0.isOn ? "" : " (switched off)") }.joined(separator: "\n"))
            case "watch":
                guard !names.isEmpty else { return .error("Say which apps to watch.") }
                var lines: [String] = []
                for name in names {
                    guard let app = Apps.identity(of: name) else { lines.append("No app called \(name) is installed."); continue }
                    let added = await watched.watch(MessageWatch.App(bundleID: app.bundleID, name: app.name))
                    lines.append(added ? "Watching \(app.name)." : "\(app.name) was already watched.")
                }
                return Tool.Result(lines.joined(separator: "\n"))
            case "stop":
                guard !names.isEmpty else { return .error("Say which apps to stop watching.") }
                let apps = await watched.apps
                var lines: [String] = []
                for name in names {
                    let bundleID = Apps.identity(of: name)?.bundleID
                    guard let app = apps.first(where: { $0.bundleID == bundleID || $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame })
                    else { lines.append("\(name) wasn't watched."); continue }
                    await watched.stop(app.bundleID)
                    lines.append("Stopped watching \(app.name).")
                }
                return Tool.Result(lines.joined(separator: "\n"))
            default:
                return .error("action must be watch, stop or list.")
            }
        }
    }
}
