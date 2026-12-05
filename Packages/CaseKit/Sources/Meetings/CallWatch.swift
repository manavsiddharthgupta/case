import Foundation

public struct CallWatch: Sendable {
    public enum Change: Equatable, Sendable {
        case start(CallApps.Seen)
        case end
    }

    static let holdBeforeStart: TimeInterval = 5
    static let quietBeforeEnd: TimeInterval = 60
    static let longestGap: TimeInterval = 15

    public private(set) var call: CallApps.Seen?
    private var holding: [String: Date] = [:]
    private var lastHeard: Date?
    private var lastLook: Date?
    private var stopped: (app: String, lastHeard: Date)?
    private var isManual = false

    public init() {}

    public mutating func update(_ calls: [CallApps.Seen], at now: Date) -> Change? {
        if let lastLook, now.timeIntervalSince(lastLook) > Self.longestGap { holding = [:] }
        lastLook = now
        for call in calls where call.isConnected { holding[call.app] = holding[call.app] ?? now }
        holding = holding.filter { app, _ in calls.contains { $0.app == app && $0.isConnected } }

        if let stopped {
            if Self.isLive(stopped.app, in: calls) {
                self.stopped = (stopped.app, now)
            } else if now.timeIntervalSince(stopped.lastHeard) >= Self.quietBeforeEnd {
                self.stopped = nil
            }
        }

        if let call {
            if let current = calls.first(where: { $0.app == call.app }), current.isLive {
                lastHeard = now
                self.call?.sources = call.sources + current.sources.filter { !call.sources.contains($0) }
            }
            guard let lastHeard, now.timeIntervalSince(lastHeard) >= Self.quietBeforeEnd else { return nil }
            self.call = nil
            self.lastHeard = nil
            return .end
        }

        guard !isManual else { return nil }
        let ready = calls.filter { call in
            guard call.isConnected, call.showsCall, call.app != stopped?.app, let since = holding[call.app] else { return false }
            return now.timeIntervalSince(since) >= Self.holdBeforeStart
        }
        guard let first = ready.min(by: { holding[$0.app]! < holding[$1.app]! }) else { return nil }
        call = first
        lastHeard = now
        return .start(first)
    }

    public mutating func stoppedByUser(at now: Date) {
        guard let call else { return }
        stopped = (call.app, now)
        self.call = nil
        lastHeard = nil
    }

    public mutating func manualMeeting(_ going: Bool) {
        isManual = going
    }

    private static func isLive(_ app: String, in calls: [CallApps.Seen]) -> Bool {
        calls.contains { $0.app == app && $0.isLive }
    }
}
