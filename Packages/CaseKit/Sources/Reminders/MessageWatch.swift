import CaseCore
import Foundation

/// Turns the Dock badges of the apps the user picked into "new message" news.
/// A badge that goes up while the user is in another app is news; one that was already there when watching began is not.
public struct MessageWatch: Sendable {
    public struct App: Codable, Sendable, Equatable, Hashable {
        public var bundleID: String
        public var name: String

        public init(bundleID: String, name: String) {
            self.bundleID = bundleID
            self.name = name
        }
    }

    public struct News: Sendable, Equatable {
        public var app: App
        /// How many came in since the last look, or nil when the badge is only a dot.
        public var count: Int?

        public init(app: App, count: Int?) {
            self.app = app
            self.count = count
        }
    }

    private var unread: [String: Int] = [:]

    public init() {}

    public mutating func update(badges: [String: String], watching: [App], front: String?) -> [News] {
        var news: [News] = []
        for app in watching {
            let now = badges[app.bundleID].map(Self.count) ?? 0
            defer { unread[app.bundleID] = now }
            guard let before = unread[app.bundleID], now > before, app.bundleID != front else { continue }
            let isCounted = badges[app.bundleID].map(Self.isNumber) ?? false
            news.append(News(app: app, count: isCounted ? now - before : nil))
        }
        unread = unread.filter { id, _ in watching.contains { $0.bundleID == id } }
        return news
    }

    /// "12" is 12, "99+" is 99, and a dot or any other mark is 1.
    static func count(_ badge: String) -> Int {
        Int(badge.prefix { $0.isNumber }) ?? (badge.trimmingCharacters(in: .whitespaces).isEmpty ? 0 : 1)
    }

    private static func isNumber(_ badge: String) -> Bool {
        badge.first?.isNumber == true
    }
}

/// The apps the user asked Case to watch for messages, kept between launches.
public actor WatchedApps {
    private let file: URL?
    public private(set) var apps: [MessageWatch.App]

    public init(file: URL? = Paths.watchedApps) {
        self.file = file
        apps = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([MessageWatch.App].self, from: $0) } ?? []
    }

    /// Adds the app, and says whether it wasn't watched already.
    @discardableResult
    public func watch(_ app: MessageWatch.App) -> Bool {
        guard !apps.contains(where: { $0.bundleID == app.bundleID }) else { return false }
        apps.append(app)
        save()
        return true
    }

    /// Stops watching the app, and says whether it was watched.
    @discardableResult
    public func stop(_ bundleID: String) -> Bool {
        let before = apps.count
        apps.removeAll { $0.bundleID == bundleID }
        guard apps.count != before else { return false }
        save()
        return true
    }

    private func save() {
        guard let file else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(apps).write(to: file, options: .atomic)
    }
}
