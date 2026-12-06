import AppKit
import ApplicationServices

/// The red counts on Dock icons, read through Accessibility: an app's way of saying something new came in.
public enum DockBadges {
    /// Each running Dock app's badge by bundle ID, like "3" or "•". Apps with no badge are left out.
    @concurrent
    public static func current() async -> [String: String] {
        guard AXIsProcessTrusted(),
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first
        else { return [:] }
        let root = AXUIElementCreateApplication(dock.processIdentifier)
        AXUIElementSetMessagingTimeout(root, 0.5)
        var badges: [String: String] = [:]
        for list in Accessibility.children(root) where Accessibility.value(list, kAXRoleAttribute) == kAXListRole as String {
            for item in Accessibility.children(list) {
                guard Accessibility.value(item, kAXSubroleAttribute) == "AXApplicationDockItem",
                      let badge: String = Accessibility.value(item, "AXStatusLabel"), !badge.isEmpty,
                      let url: URL = Accessibility.value(item, "AXURL"),
                      let bundleID = Bundle(url: url)?.bundleIdentifier
                else { continue }
                badges[bundleID] = badge
            }
        }
        return badges
    }
}
