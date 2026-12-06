import Foundation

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
    public func isQuiet(showing exchange: UUID) -> Bool {
        guard let last = exchanges.last, last.id == exchange, last.status != .working else { return false }
        return mode == .conversation || (mode == .typing && draft.isEmpty && screenshot == nil)
    }
}
