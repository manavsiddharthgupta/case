import Foundation

nonisolated struct TrackLevel {
    static let frame = 320
    static let block = 16_000
    static let window = 60
    static let targetDB: Float = -20
    static let normalDB: Float = -35
    static let floorDB: Float = -60
    static let maxGainDB: Float = 30
    static let maxPeak: Float = 0.891
    static let silentFrameDB: Float = -120

    private struct Block {
        var loudest = -Float.infinity
        var second = -Float.infinity

        mutating func hear(_ db: Float) {
            if db > loudest {
                second = loudest
                loudest = db
            } else if db > second {
                second = db
            }
        }
    }

    private var blocks: [Block] = []
    private var current = Block()
    private var samples = 0

    mutating func hear(_ frame: some Collection<Float>) {
        current.hear(Self.frameDB(frame))
        samples += frame.count
        if samples >= Self.block {
            samples -= Self.block
            if blocks.count == Self.window { blocks.removeFirst() }
            blocks.append(current)
            current = Block()
        }
    }

    var loudDB: Float? {
        (blocks + [current]).map(\.second).filter(\.isFinite).max()
    }

    var gain: Float {
        guard let loud = loudDB, loud < Self.normalDB, loud >= Self.floorDB else { return 1 }
        return pow(10, min(Self.targetDB - loud, Self.maxGainDB) / 20)
    }

    static func raise(_ samples: inout [Float], by gain: Float) {
        let peak = samples.reduce(Float(0)) { max($0, abs($1)) }
        let gain = peak > 0 ? min(gain, maxPeak / peak) : gain
        guard gain > 1 else { return }
        for index in samples.indices { samples[index] = min(max(samples[index] * gain, -1), 1) }
    }

    static func frameDB(_ frame: some Collection<Float>) -> Float {
        let energy = frame.reduce(Float(0)) { $0 + $1 * $1 } / Float(frame.count)
        return max(10 * log10(max(energy, 1e-12)), silentFrameDB)
    }
}
