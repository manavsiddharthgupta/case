import Brain
import CaseCore
import Hands

enum CaptureTools {
    static let all = [screenshot, recordScreen]

    private static let whatInput: JSON = [
        "type": "string", "enum": ["screen", "window"],
        "description": "screen (default): the whole screen the user is on. window: one app's front window, without what covers it. An app that's hidden, minimized or on another desktop is brought forward first.",
    ]

    private static let screenshot = Tool(
        name: "capture_screenshot",
        description: "Takes a screenshot for the user and saves it as a file, like ⌘⇧3, and Case copies it to the clipboard. "
            + "Use it only when they ask for a screenshot; you don't see it. To see a window yourself, use screen_look.",
        schema: Toolbox.schema(["of": whatInput, "app": TargetApp.input], optional: ["of", "app"])
    ) { input in
        do {
            let file = try await ScreenCapture.screenshot(of: target(input))
            return Tool.Result("Saved the screenshot to \(file.path).")
        } catch {
            return .error(error.localizedDescription)
        }
    }

    private static let recordScreen = Tool(
        name: "capture_recording",
        description: "Records a video of the screen for the user, without sound, and saves it as a file, like ⌘⇧5. Use it only "
            + "when they ask for a recording. It starts straight away and lasts seconds; Esc or a new question ends it "
            + "early and keeps what was recorded.",
        schema: Toolbox.schema([
            "of": whatInput, "app": TargetApp.input,
            "seconds": ["type": "integer", "description": .string(
                "How long to record, 1 to \(ScreenCapture.longestRecording). Default \(ScreenCapture.defaultRecording).")],
        ], optional: ["of", "app", "seconds"])
    ) { input in
        do {
            let seconds = input["seconds"]?.int ?? ScreenCapture.defaultRecording
            let recording = try await ScreenCapture.record(target(input), seconds: seconds)
            return Tool.Result("Saved a \(recording.seconds)-second screen recording to \(recording.file.path).")
        } catch {
            return .error(error.localizedDescription)
        }
    }

    static func appName(_ input: JSON) -> String? {
        input["app"]?.string.flatMap { $0.allSatisfy(\.isWhitespace) ? nil : $0 }
    }

    static func label(_ input: JSON) -> String {
        appName(input) ?? (input["of"]?.string == "window" ? "this window" : "your screen")
    }

    private static func target(_ input: JSON) async throws -> ScreenCapture.Target {
        let app = appName(input)
        guard app != nil || input["of"]?.string == "window" else { return .screen }
        return .window(of: try await TargetApp.named(app))
    }
}
