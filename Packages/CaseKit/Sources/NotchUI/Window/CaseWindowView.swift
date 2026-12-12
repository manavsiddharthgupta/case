import AppKit
import CaseCore
import SwiftUI

public struct CaseWindowView: View {
    let model: NotchModel
    let window: WindowModel
    let confirmations: Confirmations

    public init(model: NotchModel, window: WindowModel, confirmations: Confirmations = Confirmations()) {
        self.model = model
        self.window = window
        self.confirmations = confirmations
    }

    public var body: some View {
        HStack(spacing: 0) {
            Sidebar(model: model, window: window)
                .frame(width: 236)
            Rectangle().fill(Theme.line.opacity(0.7)).frame(width: 1)
            Group {
                switch window.page {
                case .chat: ChatPage(model: model, window: window, confirmations: confirmations)
                case .notes: NotesPage(window: window)
                case .reminders: RemindersPage(window: window)
                case .meetings: MeetingsPage(window: window)
                case .memory:
                    if window.showsVocabulary { VocabularyPage(window: window) } else { MemoryPage(window: window) }
                case .connect: ConnectAppsPage(window: window)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.surface)
        }
        .frame(minWidth: 860, minHeight: 560)
        .background(Theme.surface)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
        .background(KeyWatcher { window.isKey = $0 })
        .onChange(of: window.page, initial: true) { _, page in window.onShow(page) }
        .onChange(of: window.isKey) { _, isKey in if isKey { window.onShow(window.page) } }
    }
}

enum WindowStyle {
    static let sidebar = Color(hex: 0x0A0A0A)
    static let card = Color(hex: 0x111111)
    static let selected = Color(hex: 0x1A1A1A)
    static let composer = Color(hex: 0x0E0E0E)
    static let pageTitle = Font.system(size: 22, weight: .semibold)
    static let chatFade: CGFloat = 88
    static let headerHeight: CGFloat = 108
    static let label = Font.system(size: 13)
    static let small = Font.system(size: 12)
    static let column: CGFloat = 680
}

private struct KeyWatcher: NSViewRepresentable {
    var onChange: (Bool) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = Watching()
        view.onChange = onChange
        return view
    }

    func updateNSView(_ view: NSView, context: Context) {
        (view as? Watching)?.onChange = onChange
    }

    final class Watching: NSView {
        var onChange: (Bool) -> Void = { _ in }
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.onChange(window.isKeyWindow) }
                })
            }
            onChange(window.isKeyWindow)
        }
    }
}
