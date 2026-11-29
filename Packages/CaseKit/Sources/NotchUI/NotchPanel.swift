import AppKit
import SwiftUI

/// The floating window around the notch. It's always as big as what it shows, so it never
/// blocks clicks elsewhere, and it takes the keyboard only while typing or confirming.
public final class NotchPanel: NSPanel {
    private let model: NotchModel
    private var notch = CGRect.zero
    private var shrinking: Task<Void, Never>?
    private var wantsKeyboard = false

    public init(model: NotchModel, confirmations: Confirmations) {
        self.model = model
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        contentView = NSHostingView(rootView: NotchView(model: model, confirmations: confirmations) { [weak self] size in
            self?.fit(size)
        })
    }

    public func show(on screen: NSScreen) {
        let geometry = NotchGeometry(screen: screen)
        notch = geometry.notch
        model.notchSize = notch.size
        model.screenHeight = screen.frame.height
        model.hasNotch = geometry.hasNotch
        fit(frame.size)
        orderFrontRegardless()
    }

    /// Takes keyboard focus without bringing Case to the front, like Spotlight.
    public func takeKeyboard() {
        wantsKeyboard = true
        makeKey()
    }

    public func releaseKeyboard() {
        wantsKeyboard = false
        guard isKeyWindow else { return }
        orderOut(nil)
        orderFrontRegardless()
    }

    /// Grows at once; shrinks after the content's own animation, so nothing gets clipped mid-way.
    private func fit(_ size: CGSize) {
        guard notch != .zero else { return }
        let width = max(size.width, notch.width)
        let height = max(size.height, notch.height)
        let target = CGRect(x: notch.midX - width / 2, y: notch.maxY - height, width: width, height: height)

        shrinking?.cancel()
        if target.width >= frame.width, target.height >= frame.height {
            setFrame(target, display: true)
        } else {
            setFrame(target.union(frame), display: true)
            shrinking = Task {
                try? await Task.sleep(for: .milliseconds(320))
                if !Task.isCancelled { setFrame(target, display: true) }
            }
        }
    }

    override public func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override public var canBecomeKey: Bool { wantsKeyboard }
}
