import AVFoundation
import CaseCore
import Foundation

nonisolated enum KeptDictations {
    static let folder = Paths.support.appending(path: "dictations", directoryHint: .isDirectory)
    static let most = 10

    static var isOn: Bool { UserDefaults.standard.bool(forKey: "keepDictations") }

    static func keep(_ samples: [Float], apple: String, parakeet: String?, cleaned: String) {
        guard isOn, !samples.isEmpty else { return }
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let name = ISO8601DateFormatter().string(from: .now).replacingOccurrences(of: ":", with: "-")
            let buffer = AVAudioPCMBuffer(pcmFormat: SpeechAudio.format, frameCapacity: AVAudioFrameCount(samples.count))!
            buffer.frameLength = buffer.frameCapacity
            samples.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: samples.count) }
            let file = try AVAudioFile(forWriting: folder.appending(path: "\(name).caf"), settings: SpeechAudio.format.settings)
            try file.write(from: buffer)
            let said = try JSONEncoder().encode(["apple": apple, "parakeet": parakeet ?? "", "cleaned": cleaned])
            try said.write(to: folder.appending(path: "\(name).json"))
            let kept = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".caf") }.sorted()
            for old in kept.dropLast(most) {
                try? FileManager.default.removeItem(at: folder.appending(path: old))
                try? FileManager.default.removeItem(at: folder.appending(path: old.replacingOccurrences(of: ".caf", with: ".json")))
            }
        } catch {
            SpeechInput.log.error("A dictation couldn't be kept: \(error.localizedDescription, privacy: .public)")
        }
    }
}
