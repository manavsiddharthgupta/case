@testable import Connections
import Testing

struct BuiltInAppTests {
    private let messages = BuiltInApp.all[0]

    @Test func theFourAppsAreListedInOrder() {
        #expect(BuiltInApp.all.map(\.name) == ["Messages", "Contacts", "Reminders", "Chrome"])
        #expect(Set(BuiltInApp.all.map(\.id)).count == 4, "ids are unique")
        #expect(BuiltInApp.all.allSatisfy { !$0.use.isEmpty && !$0.needs.isEmpty })
    }

    @Test func everyPermissionIsCheckedOnceAndInOrder() {
        #expect(BuiltInApp.permissions == [.fullDiskAccess, .contacts, .reminders, .chrome, .messages])
    }

    @Test func anAppWithEverythingOnIsAllowed() {
        #expect(messages.missing(in: [.fullDiskAccess: .on, .messages: .on]) == nil)
    }

    @Test func theFirstPermissionStillOffIsAskedFor() {
        #expect(messages.missing(in: [.fullDiskAccess: .off, .messages: .off]) == .fullDiskAccess)
        #expect(messages.missing(in: [.fullDiskAccess: .on, .messages: .off]) == .messages)
        #expect(messages.missing(in: [.fullDiskAccess: .refused, .messages: .on]) == .fullDiskAccess, "a refused one too")
    }

    @Test func notKnowingIsNotTreatedAsOff() {
        #expect(messages.missing(in: [.fullDiskAccess: .on, .messages: .unknown]) == nil,
                "Messages or Chrome closed: macOS can't say, so no Allow link that would never go away")
        #expect(messages.missing(in: [:]) == nil, "nothing checked yet")
    }

    @Test func otherAppsPermissionsDontCount() {
        let contacts = BuiltInApp.all[1]
        #expect(contacts.missing(in: [.contacts: .on, .reminders: .off, .chrome: .refused]) == nil)
    }
}
