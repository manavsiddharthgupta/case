import Foundation

nonisolated struct CaptureInstant: Comparable, Hashable, Sendable {
    let nanos: Int64

    init(nanos: Int64) {
        self.nanos = nanos
    }

    init(seconds: Double) {
        nanos = Int64((seconds * 1e9).rounded())
    }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.nanos < rhs.nanos }

    static func + (instant: Self, duration: Duration) -> Self {
        Self(nanos: instant.nanos + duration.nanoseconds)
    }

    func duration(since earlier: Self) -> Duration {
        .nanoseconds(max(0, nanos - earlier.nanos))
    }

    func checkedDuration(since earlier: Self) -> Duration? {
        nanos >= earlier.nanos ? .nanoseconds(nanos - earlier.nanos) : nil
    }

    func subtracting(frames: Int, rate: Int) -> Self {
        Self(nanos: max(0, nanos - durationFor(frames: frames, rate: rate).nanoseconds))
    }
}

nonisolated func durationFor(frames: Int, rate: Int) -> Duration {
    .nanoseconds(Int64(frames) * 1_000_000_000 / Int64(rate))
}

nonisolated func samplesFor(_ duration: Duration, rate: Int) -> Int {
    Int((duration.seconds * Double(rate)).rounded())
}

nonisolated extension Duration {
    nonisolated var nanoseconds: Int64 {
        components.seconds * 1_000_000_000 + components.attoseconds / 1_000_000_000
    }

    nonisolated var seconds: Double {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }

    nonisolated func saturatingSubtract(_ other: Duration) -> Duration {
        self > other ? self - other : .zero
    }
}
