import AVFoundation
import CaseCore
import Foundation
import os
import TranscribeCpp

public nonisolated enum Parakeet {
    static let pinned = PinnedFile(
        url: URL(string: "https://huggingface.co/handy-computer/parakeet-unified-en-0.6b-gguf/resolve/7e948f21b7bdbac698d3318db9d350f1096f3b6c/parakeet-unified-en-0.6b-Q8_0.gguf")!,
        bytes: 731_357_568,
        sha256: "4b50b6dd862bf6e346929aaf4f5eaacec003bfa3f56462d6c874b41ef2f38795"
    )

    public static var downloadBytes: Int64 { pinned.bytes }
    public static let folder = Paths.models.appending(path: "parakeet", directoryHint: .isDirectory)
    static var file: URL { folder.appending(path: pinned.url.lastPathComponent) }
    static var receipt: URL { file.appendingPathExtension("verified") }

    static let shortestHold = 0.3
    static let shortestClip = 1.5
    static let trailingSilence = 6_400

    public static var isInstalled: Bool {
        (try? String(contentsOf: receipt, encoding: .utf8)) == pinned.sha256
            && FileManager.default.fileExists(atPath: file.path)
    }

    public static func install(progress: @escaping @Sendable (Double) -> Void = { _ in }) async throws {
        if !isInstalled {
            try await ModelDownload.fetch(pinned, to: file, progress: progress)
            try pinned.sha256.write(to: receipt, atomically: true, encoding: .utf8)
        }
        try await prepare()
    }

    public static func prepare() async throws {
        guard isInstalled else { return }
        try await engine.load(file)
    }

    public static func unload() {
        engine.unloadNow()
    }

    // Call before the app quits: the GPU backend crashes the process if a model is still loaded at exit,
    // so nothing may load it again afterwards.
    public static func closeForQuit() {
        engine.unloadNow(closing: true)
    }

    public static func transcribe(_ samples: [Float], bias: SpeechBias? = nil) async throws -> String {
        guard Double(samples.count) >= shortestHold * SpeechAudio.sampleRate else { return "" }
        return try await engine.transcribe(padded(samples), file: file, bias: bias, timestamps: .segment).text
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func transcribe(piece samples: [Float], bias: SpeechBias? = nil) async throws -> String {
        try await engine.transcribe(padded(samples), file: file, bias: bias, timestamps: .segment).text
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public struct TimedWord: Sendable, Equatable {
        public var text: String
        public var start: Double
        public var end: Double
    }

    static func words(_ samples: [Float], bias: SpeechBias?) async throws -> [TimedWord] {
        let transcript = try await engine.transcribe(padded(samples), file: file, bias: bias, timestamps: .word, background: true)
        return transcript.words.compactMap { word in
            let text = word.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : TimedWord(text: text, start: Double(word.t0Ms) / 1_000, end: Double(word.t1Ms) / 1_000)
        }
    }

    static func padded(_ samples: [Float]) -> [Float] {
        let shortest = Int(shortestClip * SpeechAudio.sampleRate)
        let silence = max(0, shortest - samples.count) + trailingSilence
        return samples + [Float](repeating: 0, count: silence)
    }

    private static let engine = Engine()

    private final class Engine: @unchecked Sendable {
        private let queue = DispatchQueue(label: "com.manav.case.parakeet", qos: .userInitiated)
        private var session: Session?
        private var model: Model?
        private var closed = false

        func load(_ file: URL) async throws {
            try await run { _ = try self.session(for: file) }
        }

        func unloadNow(closing: Bool = false) {
            queue.sync {
                free()
                if closing { closed = true }
            }
        }

        private func free() {
            session = nil
            model = nil
        }

        func transcribe(_ clip: [Float], file: URL, bias: SpeechBias?, timestamps: TimestampKind,
                        background: Bool = false) async throws -> Transcript {
            var options = RunOptions(timestamps: timestamps, language: "en")
            if let bias {
                options.vocabulary = bias.terms
                options.family = .parakeetVocabulary(bias.options)
            }
            if background { await Dictating.waitUntilIdle() }
            let chosen = options
            return try await run { try self.session(for: file).run(clip, options: chosen) }
        }

        private func session(for file: URL) throws -> Session {
            if let session { return session }
            if closed { throw CancellationError() }
            let model = try Model(path: file.path)
            let session = try model.session()
            _ = try session.run(Parakeet.padded([]), options: RunOptions(timestamps: .segment, language: "en"))
            self.model = model
            self.session = session
            return session
        }

        private func run<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
            try await withCheckedThrowingContinuation { continuation in
                queue.async { continuation.resume(with: Result { try work() }) }
            }
        }
    }
}

public nonisolated enum SpeechAudio {
    public static let sampleRate: Double = 16_000
    public static let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate, channels: 1, interleaved: false)!

    public static func samples(_ buffer: AVAudioPCMBuffer) -> [Float] {
        guard let channel = buffer.floatChannelData?[0] else { return [] }
        return Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
    }

    public static func buffer<S: Collection<Float>>(_ samples: S) -> AVAudioPCMBuffer? {
        guard !samples.isEmpty, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(samples.count)),
              let channel = buffer.floatChannelData?[0] else { return nil }
        for (index, sample) in samples.enumerated() { channel[index] = sample }
        buffer.frameLength = AVAudioFrameCount(samples.count)
        return buffer
    }
}

nonisolated enum Dictating {
    private static let active = OSAllocatedUnfairLock(initialState: false)
    static let longestWait = Duration.seconds(20)

    static func set(_ dictating: Bool) {
        active.withLock { $0 = dictating }
    }

    static var isActive: Bool { active.withLock { $0 } }

    static func waitUntilIdle() async {
        let deadline = ContinuousClock.now + longestWait
        while isActive, ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(250))
        }
    }
}
