import Hands

public struct BuiltInApp: Sendable, Equatable, Identifiable {
    public let id: String
    public let name: String
    public let use: String
    public let needs: [Permission]

    public static let all: [BuiltInApp] = [
        BuiltInApp(id: "messages", name: "Messages", use: "Reads and sends your iMessages and texts", needs: [.fullDiskAccess, .messages]),
        BuiltInApp(id: "contacts", name: "Contacts", use: "Finds people's numbers and emails", needs: [.contacts]),
        BuiltInApp(id: "reminders", name: "Reminders", use: "Adds, lists and finishes your reminders", needs: [.reminders]),
        BuiltInApp(id: "chrome", name: "Chrome", use: "Lists, shows and closes your tabs", needs: [.chrome]),
    ]

    public static var permissions: [Permission] {
        Permission.allCases.filter { permission in all.contains { $0.needs.contains(permission) } }
    }

    public func missing(in states: [Permission: PermissionState]) -> Permission? {
        needs.first { states[$0] == .off || states[$0] == .refused }
    }
}
