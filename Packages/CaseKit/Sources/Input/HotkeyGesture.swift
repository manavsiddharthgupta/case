/// Tells a tap of ⌥⌘ (type) from a hold (talk). Any other key, click or modifier while it's down
/// means it was part of a shortcut like ⌥⇧⌘V, so it's dropped.
nonisolated public struct HotkeyGesture: Sendable {
    public enum Action: Equatable, Sendable {
        case tap
        case holdBegan
        case holdEnded
        case holdCancelled
    }

    public static let holdDelay = Duration.milliseconds(250)

    private enum State {
        case idle, pressed, holding, ignored
    }

    private var state = State.idle

    public var isWaitingForHold: Bool { state == .pressed }

    public init() {}

    /// `hotkeyDown`: ⌥ and ⌘ are both held. `extra`: ⇧ or ⌃ is held too.
    public mutating func modifiersChanged(hotkeyDown: Bool, extra: Bool) -> Action? {
        guard hotkeyDown else { return release() }
        if extra {
            defer { state = .ignored }
            return otherInput()
        }
        if state == .idle { state = .pressed }
        return nil
    }

    public mutating func holdDelayPassed() -> Action? {
        guard state == .pressed else { return nil }
        state = .holding
        return .holdBegan
    }

    public mutating func otherInput() -> Action? {
        defer { if state != .idle { state = .ignored } }
        return state == .holding ? .holdCancelled : nil
    }

    private mutating func release() -> Action? {
        defer { state = .idle }
        return switch state {
        case .pressed: .tap
        case .holding: .holdEnded
        case .idle, .ignored: nil
        }
    }
}
