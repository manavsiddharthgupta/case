import Foundation

/// Tucks a finished answer away after a quiet while. It keeps waiting while the user is reading
/// (pointer on the card), speaking, or has typed something, and checks again each interval.
/// Hiding only closes the card; the conversation is kept for a follow-up.
public final class AutoHide {
    private let interval: Duration
    private var waiting: Task<Void, Never>?

    public init(after interval: Duration) {
        self.interval = interval
    }

    public var isWaiting: Bool { waiting != nil }

    public func start(isQuiet: @escaping () -> Bool, hide: @escaping () -> Void) {
        cancel()
        waiting = Task { [interval] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled else { return }
                if isQuiet() {
                    waiting = nil
                    return hide()
                }
            }
        }
    }

    public func cancel() {
        waiting?.cancel()
        waiting = nil
    }
}

extension NotchModel {
    /// Whether the card shows nothing but a finished `exchange`: no answer coming, no words being said or typed.
    public func isQuiet(showing exchange: UUID) -> Bool {
        guard let last = exchanges.last, last.id == exchange, last.status != .working else { return false }
        return mode == .conversation || (mode == .typing && draft.isEmpty)
    }
}
