import AppKit
import Brain
import CaseCore
import Hands

enum TargetApp {
    static let input: JSON = ["type": "string", "description": "An open app's name, like Chrome or Notes. Leave out for the app in front."]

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
