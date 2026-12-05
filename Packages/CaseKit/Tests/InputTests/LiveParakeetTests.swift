import AVFoundation
import CaseCore
import Foundation
@testable import Input
import Testing

@Suite(.enabled(if: ProcessInfo.processInfo.environment["CASE_PARAKEET"] != nil), .serialized)
struct LiveParakeetTests {
    @Test func readsKeptDictations() async throws {
        var began = Date()
        try await Parakeet.install { print(String(format: "Downloading %.0f%%", $0 * 100)) }
        #expect(Parakeet.isInstalled)
        print(String(format: "LOADED in %.1f s", Date().timeIntervalSince(began)))

        let folder = URL(filePath: ProcessInfo.processInfo.environment["CASE_PARAKEET"]!)
        let clips = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.hasSuffix(".caf") }.sorted()
        for clip in clips {
            let file = try AVAudioFile(forReading: folder.appending(path: clip))
            let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
            try file.read(into: buffer)
            let samples = SpeechAudio.samples(buffer)
            let before = try JSONDecoder().decode([String: String].self, from: Data(contentsOf: folder.appending(path: clip.replacingOccurrences(of: ".caf", with: ".json"))))
            began = Date()
            let text = try await Parakeet.transcribe(samples)
            print(String(format: "CLIP    %.1f s, read in %.0f ms", Double(samples.count) / SpeechAudio.sampleRate, Date().timeIntervalSince(began) * 1000))
            print("APPLE   \(before["apple"] ?? "")\nBEFORE  \(before["parakeet"] ?? "")\nNOW     \(text)\n")
            #expect(!text.isEmpty)
        }
        #expect(try await Parakeet.transcribe([Float](repeating: 0, count: 1_000)) == "", "a tap is no speech")
        Parakeet.unload()
    }

    @Test func vocabularyChangesWhatIsRead() async throws {
        try await Parakeet.install()
        let folder = URL(filePath: ProcessInfo.processInfo.environment["CASE_PARAKEET"]!)
        func clip(_ name: String) throws -> [Float] {
            let file = try AVAudioFile(forReading: folder.appending(path: name))
            let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
            try file.read(into: buffer)
            return SpeechAudio.samples(buffer)
        }
        let samples = try clip("2026-12-05T05-49-57Z.caf")
        let plain = try await Parakeet.transcribe(samples)
        let heardAs = try await Parakeet.transcribe(samples, bias: SpeechVocabulary.bias([VocabularyEntry(term: "Parakeet", soundsLike: ["Prakit"])], screen: []))
        let wordOnly = try await Parakeet.transcribe(samples, bias: SpeechVocabulary.bias([VocabularyEntry(term: "Parakeet")], screen: []))
        print("PLAIN     \(plain)\nHEARD AS  \(heardAs)\nWORD ONLY \(wordOnly)")
        #expect(plain.contains("Prakit"))
        #expect(heardAs.contains("Parakeet") && !heardAs.contains("Prakit"))
        #expect(try await Parakeet.transcribe(samples, bias: nil) == plain)
        Parakeet.unload()
    }

    @Test func readsLongDictationsInPieces() async throws {
        try await Parakeet.install()
        let folder = URL(filePath: ProcessInfo.processInfo.environment["CASE_PARAKEET"]!)
        for clip in try FileManager.default.contentsOfDirectory(atPath: folder.path).filter({ $0.hasSuffix(".caf") }).sorted() {
            let file = try AVAudioFile(forReading: folder.appending(path: clip))
            let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
            try file.read(into: buffer)
            let samples = SpeechAudio.samples(buffer)
            guard samples.count > 12 * 16_000 else { continue }
            let whole = try await Parakeet.transcribe(samples)
            let chunks = PauseChunks(read: { try await Parakeet.transcribe(piece: $0) }, containsSpeech: SpeechDetector.containsSpeech)
            for start in stride(from: 0, to: samples.count, by: 320) {
                chunks.observe(samples[start..<min(start + 320, samples.count)])
                try await Task.sleep(for: .milliseconds(2))
            }
            let released = Date()
            let finished = try #require(await chunks.finish(clipLength: samples.count))
            let tail = try await Parakeet.transcribe(piece: PauseChunks.trimLeadingSilence(Array(samples[finished.sealedEnd...])))
            let joined = PauseCasing.join(finished.texts, tail: tail)
            print(String(format: "PIECES  %d, tail %.1f s read in %.0f ms", finished.texts.count,
                         Double(samples.count - finished.sealedEnd) / 16_000, Date().timeIntervalSince(released) * 1000))
            print("WHOLE   \(whole)\nJOINED  \(joined)\n")
            #expect(!joined.isEmpty)
        }
        Parakeet.unload()
    }

    @Test func gateKeepsSpeechAndDropsSilence() async throws {
        for _ in 0..<100 where !SpeechDetector.isInstalled {
            _ = SpeechDetector.containsSpeech([0][...])
            try await Task.sleep(for: .milliseconds(100))
        }
        #expect(SpeechDetector.isInstalled)
        let detector = { (samples: ArraySlice<Float>) in SpeechDetector.containsSpeech(samples) }
        let folder = URL(filePath: ProcessInfo.processInfo.environment["CASE_PARAKEET"]!)
        for clip in try FileManager.default.contentsOfDirectory(atPath: folder.path).filter({ $0.hasSuffix(".caf") }).sorted() {
            let file = try AVAudioFile(forReading: folder.appending(path: clip))
            let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length))!
            try file.read(into: buffer)
            let samples = SpeechAudio.samples(buffer)
            let speech = SpeechDetector.containsSpeech(samples[...])
            print("DETECTOR \(clip): speech \(speech.map(String.init) ?? "unknown")")
            #expect(speech == true)
            #expect(!DictationCapture.Clip(samples: samples).isNearSilent(detector: detector))
        }
        let silence = [Float](repeating: 0, count: 32_000)
        #expect(DictationCapture.Clip(samples: silence).isNearSilent(detector: detector))
        let hum = (0..<32_000).map { 0.1 * sin(2 * Float.pi * 120 * Float($0) / 16_000) }
        print("DETECTOR hum: speech \(SpeechDetector.containsSpeech(hum[...]).map(String.init) ?? "unknown")")
        #expect(DictationCapture.Clip(samples: hum).isNearSilent(detector: detector))
        SpeechDetector.unload()
    }
}
