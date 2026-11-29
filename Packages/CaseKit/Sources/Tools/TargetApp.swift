import AppKit
import Brain
import CaseCore
import Hands

/// The app a screen tool works in: the one Claude names, or the one the user is in.
enum TargetApp {
    static let input: JSON = ["type": "string", "description": "An open app's name, like Chrome or Notes. Leave out for the app in front."]

    /// The notch never takes focus, so the app in front is never Case itself.
    static func named(_ name: String?) async throws -> NSRunningApplication {
        if let name {
            guard let app = await Apps.running(name) else { throw ToolError("\(name) isn't open.") }
            return app
        }
        guard let front = await MainActor.run(body: { NSWorkspace.shared.frontmostApplication }), front != .current else {
            throw ToolError("Say which app.")
        }
        return front
    }
}
