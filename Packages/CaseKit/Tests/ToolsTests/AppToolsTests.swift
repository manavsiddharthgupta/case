@testable import Tools
import Testing

/// An app that won't quit isn't always asking to save: a panel left open holds some apps too, so Claude looks.
struct AppToolsTests {
    @Test func anAppThatDidntQuitIsLookedAt() {
        let reply = AppTools.stillOpen("WhatsApp")
        #expect(reply.contains("Look at its window"))
        #expect(reply.contains("leave that to the user"), "saving stays the user's choice")
        #expect(reply.contains("close_app again"), "and anything else is closed and quit again")
    }
}
