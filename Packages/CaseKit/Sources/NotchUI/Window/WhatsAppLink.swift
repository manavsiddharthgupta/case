import CaseCore

// Where linking WhatsApp stands, as the Connect apps page shows it.
public enum WhatsAppLink: Equatable {
    case notConnected
    case linking(code: String?)
    case connected(number: String)
    case failed(String)

    public var showsCode: Bool {
        switch self {
        case .linking, .failed: true
        case .notConnected, .connected: false
        }
    }

    // What the page shows after the helper says something. Codes and failures only count while the code page is open,
    // so a late code can't reopen it after Cancel.
    public func after(_ event: WhatsAppEvent) -> WhatsAppLink {
        switch event {
        case .connected(let number):
            .connected(number: number)
        case .loggedOut:
            .notConnected
        case .notLinked:
            showsCode ? self : .notConnected
        case .code(let code):
            showsCode ? .linking(code: code) : self
        case .linkFailed(let failure):
            showsCode ? .failed(Self.words(for: failure)) : self
        case .failed:
            showsCode ? .failed(Self.couldntStart) : self
        case .disconnected, .message, .sent, .sendFailed, .contacts:
            self
        }
    }

    // What the page shows when the helper quits without being asked to.
    public var afterHelperStopped: WhatsAppLink {
        showsCode ? .failed(Self.couldntStart) : self
    }

    static func words(for failure: WhatsAppEvent.LinkFailure) -> String {
        switch failure {
        case .timeout: "The code ran out before it was scanned."
        case .offline: "Case couldn't reach WhatsApp. Check your internet."
        case .error: "Linking didn't work."
        }
    }

    static let couldntStart = "Case couldn't start WhatsApp."
}
