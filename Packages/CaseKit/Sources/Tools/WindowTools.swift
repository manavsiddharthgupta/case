import AppKit
import Brain
import CaseCore
import Hands

enum WindowTools {
    static let all = [placeWindows]

    private static let placeInput: JSON = [
        "type": "string", "enum": .array(Windows.Place.allCases.map { .string($0.rawValue) }),
        "description": .string("left/right/top/bottom are halves; the corners are quarters; thirds and two-thirds go across. "
            + "fill: as big as the screen without going full screen. center: keep its size, in the middle. "
            + "full_screen: macOS full screen, on its own desktop."),
    ]

    private static let placeWindows = Tool(
        name: "place_windows",
        description: "Moves and resizes app windows, or puts them in or out of full screen: \"Chrome left and Slack right\", "
            + "\"make Notes fill the screen\", \"exit full screen\". Give every window of one layout in a single call, so they "
            + "share a screen; the first one ends up in front. Works when a window is full screen, minimized, hidden or behind "
            + "others, so use it instead of an app's Window or View menu. The apps must be open. To take a window out of full "
            + "screen without arranging it, use fill.",
        schema: Toolbox.schema([
            "windows": [
                "type": "array", "minItems": 1, "maxItems": 6,
                "items": Toolbox.schema([
                    "app": ["type": "string", "description": "An open app's name, like Chrome."],
                    "place": placeInput,
                    "window": ["type": "string", "description": "Part of the window's title, when the app has several windows."],
                ], optional: ["window"]),
            ],
            "screen": ["type": "string", "description": .string("Which screen: its name, or laptop or external. Leave out for "
                + "the screen the user is on (one window stays on its own screen).")],
        ], optional: ["screen"])
    ) { input in
        do {
            let requests = try await requests(input["windows"]?.array ?? [])
            let said = try await Windows.place(requests, on: input["screen"]?.string)
            return Tool.Result(said.joined(separator: "\n"))
        } catch {
            return .error(error.localizedDescription)
        }
    }

    static func requests(_ windows: [JSON]) async throws -> [Windows.Request] {
        guard !windows.isEmpty else { throw ToolError("Give at least one window, like {\"app\": \"Chrome\", \"place\": \"left\"}.") }
        var requests: [Windows.Request] = []
        for window in windows {
            let name = window["app"]?.string ?? ""
            guard let place = window["place"]?.string.flatMap(Windows.Place.init(rawValue:)) else {
                throw ToolError("Say where \(name.isEmpty ? "each window" : name) goes, like left, right or fill.")
            }
            guard !name.isEmpty, let app = await Apps.running(name) else {
                throw ToolError("\(name.isEmpty ? "That app" : name) isn't open. Open it with open_app first.")
            }
            requests.append(Windows.Request(app: app, window: window["window"]?.string, place: place))
        }
        return requests
    }

    static func label(_ input: JSON) -> String {
        let windows = input["windows"]?.array ?? []
        let names = windows.compactMap { $0["app"]?.string }
        if windows.count == 1, let place = windows.first?["place"]?.string.flatMap(Windows.Place.init(rawValue:)) {
            return switch place {
            case .fullScreen: "Making \(names.first ?? "it") full screen"
            default: "Moving \(names.first ?? "the window")"
            }
        }
        return names.isEmpty ? "Arranging windows" : "Arranging " + names.joined(separator: " and ")
    }
}
