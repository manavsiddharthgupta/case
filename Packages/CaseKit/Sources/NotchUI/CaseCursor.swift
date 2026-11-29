import AppKit
import SwiftUI

/// Case's cursor: an amber arrow with a "Case" tag, gliding to where Case acts so the user can follow along. It
/// never takes clicks, so it can't get in the way, and it shows on every Space, full screen included.
public final class CursorPanel: NSPanel {
    /// Room for the arrow and its tag. The arrow's tip is at the top-left corner, with a little room for its outline.
    private static let size = CGSize(width: 76, height: 44)
    private static let tip = CGPoint(x: 3, y: 3)

    public init() {
        super.init(contentRect: CGRect(origin: .zero, size: Self.size), styleMask: [.borderless, .nonactivatingPanel],
                   backing: .buffered, defer: false)
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        ignoresMouseEvents = true
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        alphaValue = 0
        contentView = NSHostingView(rootView: CaseCursorView())
    }

    /// Glides to a point on the screen, given from the top-left of the main screen, the way Accessibility gives
    /// positions. Appears there first if it was hidden.
    public func move(to point: CGPoint, glide: Duration) {
        let frame = Self.frame(pointingAt: point, mainScreenHeight: Double(NSScreen.screens.first?.frame.height ?? 0))
        guard isVisible, alphaValue > 0 else {
            setFrame(frame, display: true)
            orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { $0.duration = 0.15; animator().alphaValue = 1 }
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = Double(glide.components.seconds) + Double(glide.components.attoseconds) / 1e18
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            animator().setFrame(frame, display: true)
            // It may be fading out from a hide just before; this move wins, so it comes back in as it glides.
            animator().alphaValue = 1
        }
    }

    /// Fades out.
    public func hide() {
        NSAnimationContext.runAnimationGroup { $0.duration = 0.3; animator().alphaValue = 0 } completionHandler: { [weak self] in
            MainActor.assumeIsolated {
                if self?.alphaValue == 0 { self?.orderOut(nil) }
            }
        }
    }

    /// The panel's frame in AppKit's coordinates, from the bottom-left, with the arrow's tip on the point.
    static func frame(pointingAt point: CGPoint, mainScreenHeight: Double) -> CGRect {
        CGRect(x: point.x - tip.x, y: mainScreenHeight - point.y - size.height + tip.y, width: size.width, height: size.height)
    }

    override public func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override public var canBecomeKey: Bool { false }
}

/// The arrow and its tag, in Case's amber, outlined dark so it shows on light and dark pages alike.
struct CaseCursorView: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            Arrow()
                .fill(Theme.accent)
                .overlay(Arrow().stroke(Theme.onAccent, lineWidth: 1.2))
                .frame(width: 14, height: 20)
                .offset(x: 3, y: 3)
                .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
            Text("Case")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.onAccent)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Capsule().fill(Theme.accent))
                .overlay(Capsule().stroke(Theme.onAccent.opacity(0.6), lineWidth: 0.8))
                .offset(x: 16, y: 20)
                .shadow(color: .black.opacity(0.3), radius: 2, y: 1)
        }
        .frame(width: 76, height: 44, alignment: .topLeading)
    }
}

/// A pointer's arrow, tip at the top-left.
private nonisolated struct Arrow: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height
        var path = Path()
        path.move(to: CGPoint(x: 0, y: 0))
        path.addLine(to: CGPoint(x: 0, y: h * 0.82))
        path.addLine(to: CGPoint(x: w * 0.3, y: h * 0.62))
        path.addLine(to: CGPoint(x: w * 0.52, y: h))
        path.addLine(to: CGPoint(x: w * 0.7, y: h * 0.92))
        path.addLine(to: CGPoint(x: w * 0.48, y: h * 0.56))
        path.addLine(to: CGPoint(x: w, y: h * 0.56))
        path.closeSubpath()
        return path.offsetBy(dx: rect.minX, dy: rect.minY)
    }
}
