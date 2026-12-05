import Foundation

public enum CallApps {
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

    public struct Seen: Equatable, Sendable {
        public var app: String
        public var name: String
        public var sources: [String]
        public var usesMic: Bool
        public var playsSound: Bool
        public var showsCall: Bool

        public init(app: String, name: String, sources: [String], usesMic: Bool, playsSound: Bool, showsCall: Bool = true) {
            self.app = app
            self.name = name
            self.sources = sources
            self.usesMic = usesMic
            self.playsSound = playsSound
            self.showsCall = showsCall
        }

        public var isLive: Bool { usesMic || playsSound && showsCall }

        public var isConnected: Bool { usesMic && playsSound }
    }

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

    static let webKitMedia = "com.apple.WebKit.GPU"
    static let faceTimeAudio = "com.apple.avconferenced"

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
            let service = seen.usesMic || seen.playsSound ? titles(seen.app).lazy.compactMap(service(inTitle:)).first : nil
            browser.name = service ?? ""
            browser.showsCall = service != nil
            return browser
        }
        .sorted { $0.app < $1.app }
    }

    static func owner(of bundleID: String) -> String? {
        if bundleID == webKitMedia { return "com.apple.Safari" }
        if bundleID == faceTimeAudio { return "com.apple.FaceTime" }
        let apps = Set(callApps.keys).union(browsers)
        if apps.contains(bundleID) { return bundleID }
        return apps.filter { bundleID.hasPrefix($0 + ".") }.max { $0.count < $1.count }
    }

    public static func service(_ seen: Seen, inTabs addresses: [String]) -> String? {
        guard browsers.contains(seen.app), !seen.showsCall, seen.usesMic else { return nil }
        return addresses.lazy.compactMap(service(inAddress:)).first
    }

    static func service(inAddress address: String) -> String? {
        if address.firstMatch(of: /^https:\/\/meet\.google\.com\/[a-z]{3}-[a-z]{4}-[a-z]{3}\b/) != nil { return "Google Meet" }
        if address.firstMatch(of: /^https:\/\/(app\.zoom\.us\/wc|[\w.]*zoom\.us\/j)\/\d+/) != nil { return "Zoom" }
        if address.firstMatch(of: /^https:\/\/teams\.(live|microsoft)\.com\//) != nil { return "Microsoft Teams" }
        return nil
    }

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
