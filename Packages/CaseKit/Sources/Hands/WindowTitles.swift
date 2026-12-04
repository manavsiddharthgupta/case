import AppKit
import ApplicationServices

/// The titles of an app's windows, read through Accessibility, which Case already has. Only the titles: unlike
/// reading a page, this never asks Chrome to build its page tree, so it's cheap enough to do every few seconds.
public enum WindowTitles {
    public nonisolated static func of(bundleID: String) -> [String] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).flatMap { app -> [String] in
            let root = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(root, 0.25)
            var windows: CFTypeRef?
            guard AXUIElementCopyAttributeValue(root, kAXWindowsAttribute as CFString, &windows) == .success,
                  let list = windows as? [AXUIElement] else { return [] }
            return list.compactMap { window in
                var title: CFTypeRef?
                guard AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title) == .success else { return nil }
                return title as? String
            }
        }
    }
}
