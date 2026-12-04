import Foundation

/// The apps calls happen in, and how to tell a call from the app just being open: a call app holding the mic. A
/// browser holds the mic for plenty besides calls, so for one the window has to show a call too.
public enum CallApps {
    /// An app process using sound, as macOS reports it.
    public struct Process: Equatable, Sendable {
        public var bundleID: String
        public var usesMic: Bool
        public var playsSound: Bool

        public init(bundleID: String, usesMic: Bool, playsSound: Bool) {
            self.bundleID = bundleID
            self.usesMic = usesMic
            self.playsSound = playsSound
        }
    }

    /// A call app as it is right now.
    public struct Seen: Equatable, Sendable {
        /// The app's own bundle ID, like "us.zoom.xos" or "com.google.Chrome".
        public var app: String
        /// "Zoom", or for a browser the service in it, like "Google Meet".
        public var name: String
        /// Every bundle ID whose sound is the call's: the app and its helpers.
        public var sources: [String]
        public var usesMic: Bool
        public var playsSound: Bool
        /// A call app always; a browser only while one of its windows shows a call.
        public var showsCall: Bool

        public init(app: String, name: String, sources: [String], usesMic: Bool, playsSound: Bool, showsCall: Bool = true) {
            self.app = app
            self.name = name
            self.sources = sources
            self.usesMic = usesMic
            self.playsSound = playsSound
            self.showsCall = showsCall
        }

        /// Still in the call: holding the mic, or playing the other side. A browser playing sound counts only while
        /// the call shows, or a video in another tab would keep a finished call going.
        public var isLive: Bool { usesMic || playsSound && showsCall }

        /// Both ways at once, as only a connected call is.
        public var isConnected: Bool { usesMic && playsSound }
    }

    /// Apps that are only ever in a call when they hold the mic.
    static let callApps: [String: String] = [
        "us.zoom.xos": "Zoom",
        "com.microsoft.teams2": "Microsoft Teams",
        "com.microsoft.teams": "Microsoft Teams",
        "com.apple.FaceTime": "FaceTime",
        "Cisco-Systems.Spark": "Webex",
        "com.cisco.webexmeetingsapp": "Webex",
        "com.webex.meetingmanager": "Webex",
        "com.tinyspeck.slackmacgap": "Slack",
        "net.whatsapp.WhatsApp": "WhatsApp",
        "desktop.WhatsApp": "WhatsApp",
    ]

    static let browsers: Set = [
        "com.google.Chrome", "com.google.Chrome.beta", "com.google.Chrome.canary", "com.apple.Safari", "company.thebrowser.Browser",
        "com.microsoft.edgemac", "org.mozilla.firefox", "com.brave.Browser", "com.vivaldi.Vivaldi", "com.operasoftware.Opera",
        "com.openai.atlas", "ai.perplexity.comet",
    ]

    /// Safari, like any WebKit app, takes the mic and plays sound from this shared process, not its own.
    static let webKitMedia = "com.apple.WebKit.GPU"
    /// FaceTime's calls, and iPhone calls taken on the Mac, run their sound in this system process.
    static let faceTimeAudio = "com.apple.avconferenced"

    /// The call apps and browsers among the processes using sound, each with its helpers folded in. `titles` gives
    /// an app's window titles, which only browsers need, to tell whether a call is showing.
    public static func seen(_ processes: [Process], titles: (String) -> [String]) -> [Seen] {
        var found: [String: Seen] = [:]
        for process in processes {
            guard let app = owner(of: process.bundleID) else { continue }
            var seen = found[app] ?? Seen(app: app, name: callApps[app] ?? "", sources: [], usesMic: false, playsSound: false)
            if !seen.sources.contains(process.bundleID) { seen.sources.append(process.bundleID) }
            seen.usesMic = seen.usesMic || process.usesMic
            seen.playsSound = seen.playsSound || process.playsSound
            found[app] = seen
        }
        return found.values.map { seen in
            guard browsers.contains(seen.app) else { return seen }
            var browser = seen
            // Titles are read only while the browser uses sound, not every few seconds all day.
            let service = seen.usesMic || seen.playsSound ? titles(seen.app).lazy.compactMap(service(inTitle:)).first : nil
            browser.name = service ?? ""
            browser.showsCall = service != nil
            return browser
        }
        .sorted { $0.app < $1.app }
    }

    /// The app a process belongs to: itself, the app whose helper it is ("com.google.Chrome.helper.renderer"), or
    /// Safari for WebKit's media process. Nil for anything that isn't a call app or a browser.
    static func owner(of bundleID: String) -> String? {
        if bundleID == webKitMedia { return "com.apple.Safari" }
        if bundleID == faceTimeAudio { return "com.apple.FaceTime" }
        let apps = Set(callApps.keys).union(browsers)
        if apps.contains(bundleID) { return bundleID }
        return apps.filter { bundleID.hasPrefix($0 + ".") }.max { $0.count < $1.count }
    }

    /// For a browser whose windows Accessibility can't see, like one on another desktop or in full screen: the call
    /// its tabs' addresses show. Only while it holds the mic, which a muted call still does; sound alone could be a
    /// video beside a meeting tab left open. And only a meeting room's address, not the service's home page.
    public static func service(_ seen: Seen, inTabs addresses: [String]) -> String? {
        guard browsers.contains(seen.app), !seen.showsCall, seen.usesMic else { return nil }
        return addresses.lazy.compactMap(service(inAddress:)).first
    }

    static func service(inAddress address: String) -> String? {
        if address.firstMatch(of: /^https:\/\/meet\.google\.com\/[a-z]{3}-[a-z]{4}-[a-z]{3}\b/) != nil { return "Google Meet" }
        if address.firstMatch(of: /^https:\/\/(app\.zoom\.us\/wc|[\w.]*zoom\.us\/j)\/\d+/) != nil { return "Zoom" }
        // Teams' meeting and chat pages share an address, so for Teams the mic is all there is to go on.
        if address.firstMatch(of: /^https:\/\/teams\.(live|microsoft)\.com\//) != nil { return "Microsoft Teams" }
        return nil
    }

    /// The call service a browser window's title shows, like "Meet – abc-defg-hij – Google Chrome", or a tab's address does.
    public static func service(inTitle title: String) -> String? {
        let title = title.trimmingCharacters(in: .whitespaces)
        if title.firstMatch(of: /^Meet\s*[-–—:|]|meet\.google\.com|Google Meet/) != nil { return "Google Meet" }
        if title.firstMatch(of: /(?i)microsoft teams|\bteams\.(microsoft|live)\.com/) != nil { return "Microsoft Teams" }
        if title.firstMatch(of: /(?i)zoom meeting|zoom workplace|\bapp\.zoom\.us|^zoom\s*[-–|]|^zoom$/) != nil { return "Zoom" }
        if title.firstMatch(of: /(?i)jitsi meet|meet\.jit\.si/) != nil { return "Jitsi Meet" }
        if title.firstMatch(of: /(?i)\bwebex\b/) != nil { return "Webex" }
        if title.firstMatch(of: /(?i)\bwhereby\b/) != nil { return "Whereby" }
        if title.firstMatch(of: /(?i)slack.*huddle|huddle.*slack/) != nil { return "Slack" }
        return nil
    }
}
