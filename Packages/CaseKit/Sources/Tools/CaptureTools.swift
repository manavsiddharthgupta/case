import AppKit
import Brain
import CaseCore
import Hands

/// Screenshots and screen recordings the user asks for ("take a screenshot of this", "record my screen for 30 seconds").
/// They're saved where the user's own screenshots go, like ⌘⇧3 and ⌘⇧5, so they're kept and can be shared.
enum CaptureTools {
    static let all = [screenshot, recordScreen]

    private static let whatInput: JSON = [
        "type": "string", "enum": ["screen", "window"],
        "description": "screen (default): the whole screen the user is on. window: one app's front window, even if covered; if it's on another desktop, the app is brought over first.",
    ]

    private static let screenshot = Tool(
        name: "screenshot",
        description: "Takes a screenshot for the user and saves it as a file, like ⌘⇧3, and copies it to the clipboard. "
            + "Use it whenever they ask for a screenshot or to capture something. Not for seeing the screen yourself: that's look.",
        schema: Toolbox.schema(["of": whatInput, "app": TargetApp.input], optional: ["of", "app"])
    ) { input in
        do {
            let target = try await target(input)
            let file = try await ScreenCapture.screenshot(of: target)
            await ScreenCapture.copy(file)
            let text = "Saved the screenshot to \(file.path) and copied it to the clipboard. Here it is, to check it shows "
                + "what they asked for."
            return Tool.Result(text, image: await ScreenCapture.preview(of: file).map { Tool.Image(data: $0, type: "image/jpeg") })
        } catch {
            return .error(error.localizedDescription)
        }
    }

    private static let recordScreen = Tool(
        name: "record_screen",
        description: "Records a video of the screen for the user and saves it as a file, like ⌘⇧5. Recording starts "
            + "straight away and lasts `seconds` (default \(ScreenCapture.defaultRecording), at most "
            + "\(ScreenCapture.longestRecording)); Esc ends it early and keeps what was recorded. With of: window, only that "
            + "window is recorded, even if other windows cover it. No sound is recorded.",
        schema: Toolbox.schema([
            "of": whatInput, "app": TargetApp.input,
            "seconds": ["type": "integer", "description": .string("How long to record, 1 to \(ScreenCapture.longestRecording).")],
        ], optional: ["of", "app", "seconds"])
    ) { input in
        do {
            let target = try await target(input)
            let seconds = input["seconds"]?.int ?? ScreenCapture.defaultRecording
            let recorded = try await ScreenCapture.record(target, seconds: seconds)
            return Tool.Result("Saved a \(recorded.seconds)-second screen recording to \(recorded.file.path).")
        } catch {
            return .error(error.localizedDescription)
        }
    }

    /// The whole screen unless they asked for a window, or named an app
    private static func target(_ input: JSON) async throws -> ScreenCapture.Target {
        guard input["of"]?.string == "window" || input["app"]?.string != nil else { return .screen }
        let app = try await TargetApp.named(input["app"]?.string)
        return .window(of: app.processIdentifier, named: app.localizedName ?? "The app")
    }
}
