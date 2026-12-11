import Hands
import Knowledge
import Testing

struct ConnectAppsTests {
    @Test func builtInAppsMatchTheAppsInMemory() {
        #expect(Set(BuiltInApp.all.map(\.id)) == Set(KnownApp.allCases.map(\.rawValue)), "Memory → Apps and Connect apps list the same apps")
        for app in BuiltInApp.all {
            #expect(KnownApp(rawValue: app.id)?.name == app.name)
        }
    }
}
