import CaseCore
import Foundation

/// Turns what macOS shows about the apps the user picked into "new message" news.
///
/// Two signs, best first:
/// - A notification banner from the app: it says who wrote and what, so it's news on its own.
/// - The app's Dock badge going up: it only says how many. A rise waits a moment in case its banner follows,
///   so one message isn't told twice, and is dropped if a banner from that app was just told.
///
/// Banners and badges already showing when watching began aren't news. Nothing is news while the user is in the app.
public struct MessageWatch: Sendable {
    public struct App: Codable, Sendable, Equatable, Hashable {
        public var bundleID: String
        public var name: String
        /// Switched off apps stay in the list but aren't watched.
        public var isOn: Bool

        public init(bundleID: String, name: String, isOn: Bool = true) {
            self.bundleID = bundleID
            self.name = name
            self.isOn = isOn
        }

        public init(from decoder: any Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            bundleID = try values.decode(String.self, forKey: .bundleID)
            name = try values.decode(String.self, forKey: .name)
            isOn = try values.decodeIfPresent(Bool.self, forKey: .isOn) ?? true
        }
    }

    /// A notification banner on screen, as Notification Center describes it.
    public struct Banner: Sendable, Equatable {
        public var id: String
        /// Starts with the sending app's name: "WhatsApp, Priya, Sending the deck now".
        public var spoken: String
        public var title: String
        public var subtitle: String
        public var body: String

        public init(id: String, spoken: String, title: String, subtitle: String = "", body: String = "") {
            self.id = id
            self.spoken = spoken
            self.title = title
            self.subtitle = subtitle
            self.body = body
        }

        func isFrom(_ app: App) -> Bool {
            spoken.lowercased().hasPrefix(app.name.lowercased() + ",")
        }
    }

    public struct News: Sendable, Equatable {
        public var app: App
        /// How many came in, or nil when the badge is only a dot.
        public var count: Int?
        /// Who wrote and what they said, from the banner.
        public var sender: String?
        public var text: String?

        public init(app: App, count: Int?, sender: String? = nil, text: String? = nil) {
            self.app = app
            self.count = count
            self.sender = sender
            self.text = text
        }
    }

    /// How long a badge rise waits for its banner.
    static let bannerWait: TimeInterval = 3
    /// How long after a banner a badge rise from the same app is taken to be the same message.
    static let sameMessage: TimeInterval = 15
    /// More new banners than this at once means Notification Center's list was opened, not that messages came in.
    static let mostAtOnce = 3
    private static let mostRemembered = 2_000

    private var unread: [String: Int] = [:]
    private var rising: [String: (count: Int?, since: Date)] = [:]
    private var lastBanner: [String: Date] = [:]
    private var seenBanners: Set<String>?

    public init() {}

    public mutating func update(badges: [String: String], banners: [Banner] = [], watching: [App], front: String?,
                                now: Date = .now) -> [News] {
        var news = fromBanners(banners, watching: watching, front: front, now: now)
        for app in watching {
            let count = badges[app.bundleID].map(Self.count) ?? 0
            defer { unread[app.bundleID] = count }
            if app.bundleID == front || lastBanner[app.bundleID].map({ now.timeIntervalSince($0) < Self.sameMessage }) == true {
                rising[app.bundleID] = nil
                continue
            }
            if count == 0 { rising[app.bundleID] = nil }
            if let before = unread[app.bundleID], count > before {
                let isCounted = badges[app.bundleID].map(Self.isNumber) ?? false
                let added = isCounted ? count - before : nil
                if let waiting = rising[app.bundleID] {
                    rising[app.bundleID] = (waiting.count.flatMap { old in added.map { old + $0 } }, waiting.since)
                } else {
                    rising[app.bundleID] = (added, now)
                }
            }
            if let waiting = rising[app.bundleID], now.timeIntervalSince(waiting.since) >= Self.bannerWait {
                news.append(News(app: app, count: waiting.count))
                rising[app.bundleID] = nil
            }
        }
        let ids = Set(watching.map(\.bundleID))
        unread = unread.filter { ids.contains($0.key) }
        rising = rising.filter { ids.contains($0.key) }
        return news
    }

    private mutating func fromBanners(_ banners: [Banner], watching: [App], front: String?, now: Date) -> [News] {
        let fresh = banners.filter { !(seenBanners?.contains($0.id) ?? false) }
        defer {
            var seen = seenBanners ?? []
            if seen.count > Self.mostRemembered { seen = [] }
            seenBanners = seen.union(banners.map(\.id))
        }
        guard seenBanners != nil, fresh.count <= Self.mostAtOnce else { return [] }
        return fresh.compactMap { banner in
            guard let app = watching.first(where: banner.isFrom), app.bundleID != front else { return nil }
            lastBanner[app.bundleID] = now
            rising[app.bundleID] = nil
            let words = [banner.subtitle, banner.body].filter { !$0.isEmpty }.joined(separator: " · ")
            return News(app: app, count: 1, sender: banner.title.isEmpty ? nil : banner.title, text: words.isEmpty ? nil : words)
        }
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

    /// The apps being watched right now: the ones switched on.
    public var watching: [MessageWatch.App] { apps.filter(\.isOn) }

    public init(file: URL? = Paths.watchedApps) {
        self.file = file
        apps = file.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([MessageWatch.App].self, from: $0) } ?? []
    }

    /// Adds the app, or switches it back on, and says whether it wasn't watched already.
    @discardableResult
    public func watch(_ app: MessageWatch.App) -> Bool {
        if let index = apps.firstIndex(where: { $0.bundleID == app.bundleID }) {
            guard !apps[index].isOn else { return false }
            apps[index].isOn = true
        } else {
            apps.append(MessageWatch.App(bundleID: app.bundleID, name: app.name))
        }
        save()
        return true
    }

    /// Switches an app in the list on or off.
    public func turn(_ bundleID: String, on isOn: Bool) {
        guard let index = apps.firstIndex(where: { $0.bundleID == bundleID }), apps[index].isOn != isOn else { return }
        apps[index].isOn = isOn
        save()
    }

    /// Takes the app off the list, and says whether it was there.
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
