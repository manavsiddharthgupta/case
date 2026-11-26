import AppKit

/// Where the notch is on a screen, in screen coordinates (origin bottom left). Screens without a
/// notch get a pill of the same height as the menu bar, centred at the top.
public struct NotchGeometry: Equatable {
    public let notch: CGRect
    public let hasNotch: Bool

    private static let fallbackWidth: CGFloat = 200

    public init(screen: NSScreen) {
        let frame = screen.frame
        if screen.safeAreaInsets.top > 0, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            // The notch is whatever the two clear areas beside it leave over.
            let width = frame.width - left.width - right.width
            let height = screen.safeAreaInsets.top
            notch = CGRect(x: frame.midX - width / 2, y: frame.maxY - height, width: width, height: height)
            hasNotch = true
        } else {
            let height = max(frame.maxY - screen.visibleFrame.maxY, 24)
            notch = CGRect(x: frame.midX - Self.fallbackWidth / 2, y: frame.maxY - height, width: Self.fallbackWidth, height: height)
            hasNotch = false
        }
    }
}
