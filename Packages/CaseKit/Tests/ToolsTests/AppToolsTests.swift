@testable import Tools
import Testing

struct AppToolsTests {
    @Test func anAppThatDidntQuitIsLookedAt() {
        let reply = AppTools.stillOpen("WhatsApp")
        #expect(reply.contains("Look at its window"))
        #expect(reply.contains("leave that to the user"), "saving stays the user's choice")
        #expect(reply.contains("apps_quit again"), "and anything else is closed and quit again")
    }
}
