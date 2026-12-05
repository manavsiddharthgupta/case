import Foundation

nonisolated struct FrameLevel: Sendable {
    var quiet: Bool
    var speech: Bool
}

nonisolated struct SpeechFrames: Sendable {
    static let sampleRate = 16_000
    static let frameSamples = sampleRate / 50
    static let speechMargin: Float = 12
    static let quietMargin: Float = 4
    static let minimumSpeech: Float = -55
    static let quietMinimum: Float = -70
    static let lowestFloor: Float = -90
    static let floorRisePerFrame: Float = 0.06

    private var floor: Float?

    static func level(_ frame: ArraySlice<Float>) -> Float {
        let count = Float(frame.count)
        let mean = frame.reduce(0, +) / count
        let energy = frame.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / count
        return energy.isFinite ? 10 * log10(max(energy, 1e-18)) : 0
    }

    static func quiet(at level: Float, floor: Float) -> Bool {
        level <= max(max(floor, lowestFloor) + quietMargin, quietMinimum)
    }

    mutating func classify(_ frame: ArraySlice<Float>) -> FrameLevel {
        let (level, floor) = measure(frame)
        return FrameLevel(quiet: Self.quiet(at: level, floor: floor),
                          speech: level > max(floor + Self.speechMargin, Self.minimumSpeech))
    }

    private mutating func measure(_ frame: ArraySlice<Float>) -> (level: Float, floor: Float) {
        let level = Self.level(frame)
        let floor: Float = if let current = self.floor, level >= current {
            current + Self.floorRisePerFrame
        } else {
            max(level, Self.lowestFloor)
        }
        self.floor = floor
        return (level, floor)
    }
}
