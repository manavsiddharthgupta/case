import Foundation

/// When a meeting starts and ends, from what the call apps are doing, looked at every couple of seconds. A meeting
/// starts once a call app has held the mic and played sound for a few seconds: a connected call does both, while a
/// voice note only listens and a waiting room only plays a preview. It ends once the
/// call app has stopped both listening and playing for a minute: muting can let go of the mic, but a call keeps
/// playing the other side the whole time. Nothing here records; it only decides.
public struct CallWatch: Sendable {
    public enum Change: Equatable, Sendable {
        case start(CallApps.Seen)
        case end
    }

    /// How long a call app holds the mic before it's a call.
    static let holdBeforeStart: TimeInterval = 5
    /// How long a call app is silent both ways before the call's over. Rides out headphones reconnecting.
    static let quietBeforeEnd: TimeInterval = 60
    /// A gap longer than this between looks, like the Mac sleeping, means the mic wasn't seen held all along.
    static let longestGap: TimeInterval = 15

    /// The call being recorded, started by this watch.
    public private(set) var call: CallApps.Seen?
    /// Since when each call app has held the mic and played sound, without a break.
    private var holding: [String: Date] = [:]
    private var lastHeard: Date?
    private var lastLook: Date?
    /// A call the user stopped: it isn't started again until it's over.
    private var stopped: (app: String, lastHeard: Date)?
    /// A meeting the user started themselves, like one in a room, is going: calls don't start another.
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
                // A helper that started mid-call, like Chrome's for a new tab, is the call's sound too.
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

    /// The user pressed Stop on a call Case started: it's left alone until it ends, then a new call starts again.
    public mutating func stoppedByUser(at now: Date) {
        guard let call else { return }
        stopped = (call.app, now)
        self.call = nil
        lastHeard = nil
    }

    /// A meeting the user started, which only they stop. Calls don't start one meanwhile.
    public mutating func manualMeeting(_ going: Bool) {
        isManual = going
    }

    private static func isLive(_ app: String, in calls: [CallApps.Seen]) -> Bool {
        calls.contains { $0.app == app && $0.isLive }
    }
}
