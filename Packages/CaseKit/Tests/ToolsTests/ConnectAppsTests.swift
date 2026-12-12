import Connections
import Knowledge
import Testing

struct ConnectAppsTests {
    @Test func builtInAppsMatchTheAppsInMemory() {
        #expect(Set(KnownApp.allCases.map(\.rawValue)).subtracting(BuiltInApp.all.map(\.id)) == ["whatsapp"],
                "Memory → Apps has every built-in app, and WhatsApp once it's connected")
        for app in BuiltInApp.all {
            #expect(KnownApp(rawValue: app.id)?.name == app.name)
        }
    }
}
