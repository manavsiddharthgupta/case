import AppKit
import SwiftUI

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
        let moved = geometry.notch != notch
        notch = geometry.notch
        model.notchSize = notch.size
        model.screenHeight = screen.frame.height
        model.hasNotch = geometry.hasNotch
        if moved {
            // A jump to another screen: go straight there, without the grow-then-shrink meant for size changes
            shrinking?.cancel()
            let size = CGSize(width: max(frame.width, notch.width), height: max(frame.height, notch.height))
            setFrame(CGRect(x: notch.midX - size.width / 2, y: notch.maxY - size.height, width: size.width, height: size.height),
                     display: true)
        } else {
            fit(frame.size)
        }
        orderFrontRegardless()
    }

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
