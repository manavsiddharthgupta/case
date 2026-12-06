import AppKit
import ApplicationServices

/// The notification banners macOS is showing right now, read through Accessibility.
/// Each one says which app sent it and its title, subtitle and body, like "WhatsApp", "Priya", "", "Sending the deck now".
public enum NotificationBanners {
    public struct Banner: Sendable, Equatable, Hashable {
        public var id: String
        /// The sending app's name and the banner's words, as Notification Center reads them out: "WhatsApp, Priya, Sending the deck now".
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
    }

    private static let mostElements = 600

    @concurrent
    public static func current() async -> [Banner] {
        guard AXIsProcessTrusted(),
              let center = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.notificationcenterui").first
        else { return [] }
        let root = AXUIElementCreateApplication(center.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.5)
        var banners: [Banner] = []
        var queue = (Accessibility.value(root, kAXWindowsAttribute) as [AXUIElement]?) ?? []
        var seen = 0
        while !queue.isEmpty, seen < mostElements {
            let element = queue.removeFirst()
            seen += 1
            guard Accessibility.value(element, kAXSubroleAttribute) == "AXNotificationCenterBanner" else {
                queue += Accessibility.children(element)
                continue
            }
            if let banner = banner(element) { banners.append(banner) }
        }
        return banners
    }

    private static func banner(_ element: AXUIElement) -> Banner? {
        guard let spoken: String = Accessibility.value(element, kAXDescriptionAttribute), !spoken.isEmpty else { return nil }
        var parts: [String: String] = [:]
        for child in Accessibility.children(element) {
            guard let name: String = Accessibility.value(child, kAXIdentifierAttribute),
                  let text: String = Accessibility.value(child, kAXValueAttribute) else { continue }
            parts[name] = text
        }
        let id: String = Accessibility.value(element, kAXIdentifierAttribute) ?? spoken
        return Banner(id: id, spoken: spoken, title: parts["title"] ?? "", subtitle: parts["subtitle"] ?? "", body: parts["body"] ?? "")
    }
}
