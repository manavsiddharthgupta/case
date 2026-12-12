import CaseCore
import Connections
import Hands
import NotchUI
import Tools

final class ConnectKeeper {
    let whatsApp = WhatsAppConnection()
    private let window: WindowModel

    init(window: WindowModel) {
        self.window = window
        window.onAllowApp = { [weak self] id in self?.allow(id) }
        window.onConnectWhatsApp = { [weak self] in self?.startLinking() }
        window.onCancelWhatsApp = { [weak self] in self?.cancelLinking() }
        window.onDisconnectWhatsApp = { [weak self] in self?.disconnect() }
        whatsApp.onEvent = { [weak self] event in self?.show(event) }
        whatsApp.onStopped = { [weak self] in self?.helperStopped() }
    }

    // Reconnects a WhatsApp that was linked before. Without a saved session nothing starts until Connect is clicked.
    func start() {
        whatsApp.start()
    }

    func refresh() {
        Task {
            let states = await Self.states(of: BuiltInApp.permissions)
            window.builtInApps = BuiltInApp.all.map { app in
                BuiltInAppRow(id: app.id, name: app.name, use: app.use, isAllowed: app.missing(in: states) == nil)
            }
        }
    }

    // MARK: Built-in apps

    private func allow(_ id: String) {
        guard let app = BuiltInApp.all.first(where: { $0.id == id }) else { return }
        Task {
            if let missing = app.missing(in: await Self.states(of: app.needs)) { await Permissions.ask(missing) }
            refresh()
        }
    }

    private static func states(of permissions: [Permission]) async -> [Permission: PermissionState] {
        var states: [Permission: PermissionState] = [:]
        for permission in permissions { states[permission] = await Permissions.state(of: permission) }
        return states
    }

    // MARK: WhatsApp

    // Linking only goes on while its page is open: leaving it stops the codes and the helper.
    func leftPage() {
        if window.whatsApp.showsCode { cancelLinking() }
    }

    private func startLinking() {
        window.whatsApp = .linking(code: nil)
        whatsApp.link()
    }

    private func cancelLinking() {
        window.whatsApp = .notConnected
        whatsApp.cancel()
    }

    private func disconnect() {
        window.whatsApp = .notConnected
        whatsApp.logout()
        Toolbox.forgetWhatsAppNames()
        ActivityLog.record("whatsapp disconnected", [:])
    }

    private func show(_ event: WhatsAppEvent) {
        window.whatsApp = window.whatsApp.after(event)
        if event == .loggedOut { Toolbox.forgetWhatsAppNames() }
        record(event)
    }

    private func helperStopped() {
        window.whatsApp = window.whatsApp.afterHelperStopped
    }

    // Only what happened is logged, never a code, a number or a message.
    private func record(_ event: WhatsAppEvent) {
        switch event {
        case .connected: ActivityLog.record("whatsapp connected", [:])
        case .loggedOut: ActivityLog.record("whatsapp unlinked", [:])
        case .linkFailed(let failure): ActivityLog.record("whatsapp link failed", ["reason": .string(failure.rawValue)])
        default: break
        }
    }
}
