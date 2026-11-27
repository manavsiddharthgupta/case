import Brain
import CaseCore
import Foundation
import Hands

/// The user's Chrome tabs: list them, show one, or close some.
enum BrowserTools {
    static func all(confirm: @escaping Confirm) -> [Tool] {
        [tabs(confirm: confirm)]
    }

    private static func tabs(confirm: @escaping Confirm) -> Tool {
        Tool(
            name: "browser_tabs",
            description: "The user's Google Chrome tabs. \"list\" gives each tab's id, title and site, front window first. "
                + "\"show\" brings one tab to the front; \"close\" closes tabs. List first to get ids. "
                + "Closing more than one tab asks the user first. Use read_page to read the tab that's showing.",
            schema: Toolbox.schema([
                "action": ["type": "string", "enum": ["list", "show", "close"]],
                "tabs": ["type": "array", "items": ["type": "string"], "description": "Tab ids from list, for show and close."],
            ], optional: ["tabs"])
        ) { input in
            do {
                let open = try await Chrome.tabs()
                let action = input["action"]?.string
                if action == "list" { return Tool.Result(list(open)) }
                let chosen = try (input["tabs"]?.array?.compactMap(\.string) ?? []).map { id in
                    guard let tab = open.first(where: { $0.id == id }) else { throw Chrome.Failure.noSuchTab(id) }
                    return tab
                }
                switch action {
                case "show":
                    guard let tab = chosen.first else { return .error("Say which tab to show.") }
                    try await Chrome.show(tab)
                    return Tool.Result("Showing \(tab.title).")
                case "close":
                    guard !chosen.isEmpty else { return .error("Say which tabs to close.") }
                    if chosen.count > 1 {
                        let titles = chosen.prefix(5).map { "· \($0.title.shortened(to: 80))" }.joined(separator: "\n")
                        let asked = Confirmation(title: "Close \(chosen.count) Chrome tabs?", detail: titles, action: "Close")
                        guard await confirm(asked) else { return .error("The user said no, so the tabs are still open.") }
                    }
                    for tab in chosen { try await Chrome.close(tab) }
                    return Tool.Result(chosen.count == 1 ? "Closed \(chosen[0].title)." : "Closed \(chosen.count) tabs.")
                default:
                    return .error("The action must be list, show or close.")
                }
            } catch {
                return .error(error.localizedDescription)
            }
        }
    }

    static func list(_ tabs: [Chrome.Tab]) -> String {
        guard !tabs.isEmpty else { return "Chrome has no tabs open." }
        let windows = Dictionary(grouping: tabs, by: \.window)
        let order = tabs.map(\.window).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }
        return order.enumerated().map { number, window in
            let lines = windows[window, default: []].map { tab in
                let site = URL(string: tab.url)?.host() ?? tab.url
                return "- [\(tab.id)] \(tab.title.shortened(to: 80)) — \(site)\(tab.isActive ? " (showing)" : "")"
            }
            return (order.count > 1 ? "Window \(number + 1):\n" : "") + lines.joined(separator: "\n")
        }
        .joined(separator: "\n")
    }}
