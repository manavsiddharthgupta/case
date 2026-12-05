import AVFoundation
import Cleanup
import os
import Speech

public final class SpeechInput {
    public enum Failure: LocalizedError {
        case microphoneDenied, noMicrophone, unsupported

        public var errorDescription: String? {
            switch self {
            case .microphoneDenied: "Case needs the microphone. Allow it in System Settings → Privacy & Security."
            case .noMicrophone: "Couldn't find a microphone."
            case .unsupported: "Speech recognition isn't available for this language."
            }
        }
    }

    nonisolated static let log = Logger(subsystem: "com.manav.case", category: "voice")

    public var onText: (_ settled: String, _ draft: String) -> Void = { _, _ in }
    public var onLevel: (Double) -> Void = { _ in }

    public let screenTerms = ScreenTerms()
    private let microphone = OpenMicrophone.shared
    private var apple: (locale: Locale, format: AVAudioFormat)?
    private var starting: Task<Void, any Error>?
    private var analyzer: SpeechAnalyzer?
    private var toApple: AsyncStream<AnalyzerInput>.Continuation?
    private var results: Task<Void, Never>?
    private var drafting = false
    private var chunks: PauseChunks?
    private var final = ""
    private var partial = ""
    private var warmedParakeet = false

    public init() {}

    public func prepare() async throws {
        microphone.start()
        SpeechDetector.prepare()
        if !warmedParakeet, Parakeet.isInstalled {
            warmedParakeet = true
            Task.detached {
                do {
                    try await Parakeet.prepare()
                } catch {
                    Self.log.error("Parakeet didn't load: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
        if apple != nil { return }
        var locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current)
        if locale == nil { locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US")) }
        guard let locale else { throw Failure.unsupported }

        let transcriber = Self.transcriber(locale)
        if let download = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await download.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw Failure.unsupported }
        apple = (locale, format)
    }

    public func start(pressedAt: Double) {
        SpeechCleanup.prepare()
        final = ""
        partial = ""
        drafting = Parakeet.isInstalled
        screenTerms.renew()
        Dictating.set(true)
        microphone.begin(pressedAt: pressedAt)
        if drafting {
            let screenTerms = screenTerms
            let chunks = PauseChunks(read: { try await Parakeet.transcribe(piece: $0, bias: SpeechVocabulary.dictation(screen: screenTerms.current)) },
                                     containsSpeech: SpeechDetector.containsSpeech)
            microphone.attach { chunks.observe($0) }
            self.chunks = chunks
        }
        starting = Task { try await begin() }
    }

    public func stop(releasedAt: Double, cleaningUp: Bool = true) async throws -> String {
        defer {
            chunks?.cancel()
            clear()
        }
        let screen = screenTerms.current
        let terms = SpeechVocabulary.dictationTerms(screen: screen)
        do {
            try await starting?.value
        } catch {
            microphone.cancel()
            throw error
        }
        let finish = await microphone.end(releasedAt: releasedAt)
        toApple?.finish()
        let heard = try await appleWords()
        guard case .transcribe(let clip) = finish else { return "" }
        guard !clip.isNearSilent(detector: SpeechDetector.containsSpeech) else {
            Self.log.info("Nothing was said, so the capture is dropped")
            return ""
        }
        let best = await bestReading(of: clip.samples, apple: heard, chunks: chunks, screen: screen)
        let cleaned = cleaningUp ? await SpeechCleanup.clean(best.text, heardBy: best.recognizer, language: best.language, terms: terms) : best.text
        if drafting { KeptDictations.keep(clip.samples, apple: heard, parakeet: best.parakeet, cleaned: cleaned) }
        return cleaned
    }

    private func appleWords() async throws -> String {
        if drafting {
            if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
        } else {
            try await analyzer?.finalizeAndFinishThroughEndOfInput()
            await results?.value
        }
        return (final + partial).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func bestReading(of samples: [Float], apple heard: String, chunks: PauseChunks?, screen: [String]) async
        -> (text: String, recognizer: SpeechCleanup.Recognizer, language: String, parakeet: String?) {
        let apple = (text: heard, recognizer: SpeechCleanup.Recognizer.apple,
                     language: self.apple?.locale.identifier(.bcp47) ?? "en", parakeet: String?.none)
        guard drafting else { return apple }
        do {
            let started = ContinuousClock.now
            let (read, pieces) = try await Self.parakeet(samples, chunks: chunks, screen: screen)
            let took = Int((ContinuousClock.now - started) / .milliseconds(1))
            Self.log.info("Parakeet read \(Double(samples.count) / SpeechAudio.sampleRate, format: .fixed(precision: 1), privacy: .public) s in \(took, privacy: .public) ms after the release, \(pieces, privacy: .public) pieces read before it")
            return read.isEmpty ? apple : (read, .parakeet, "en", read)
        } catch {
            Self.log.error("Parakeet couldn't read it, so Apple's words are used: \(error.localizedDescription, privacy: .public)")
            return apple
        }
    }

    private static func parakeet(_ samples: [Float], chunks: PauseChunks?, screen: [String]) async throws -> (text: String, pieces: Int) {
        let bias = SpeechVocabulary.dictation(screen: screen)
        guard let finished = await chunks?.finish(clipLength: samples.count) else {
            return (try await Parakeet.transcribe(samples, bias: bias), 0)
        }
        let terms = SpeechVocabulary.dictationTerms(screen: screen)
        let tail = Array(samples[finished.sealedEnd...])
        guard !tail.isEmpty, SpeechDetector.containsSpeech(tail[...]) != false else {
            return (PauseCasing.join(finished.texts, tail: "", terms: terms), finished.texts.count)
        }
        let text = try await Parakeet.transcribe(piece: PauseChunks.trimLeadingSilence(tail), bias: bias)
        return (PauseCasing.join(finished.texts, tail: text, terms: terms), finished.texts.count)
    }

    public func cancel() {
        chunks?.cancel()
        starting?.cancel()
        microphone.cancel()
        toApple?.finish()
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
        clear()
    }

    private func clear() {
        Dictating.set(false)
        onLevel(0)
        chunks = nil
        starting = nil
        analyzer = nil
        toApple = nil
        results = nil
    }

    private static func transcriber(_ locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
    }

    private func begin() async throws {
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw Failure.microphoneDenied }
        microphone.openForDictation()
        try await prepare()
        guard let apple else { return }
        try Task.checkCancellation()

        let (audio, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
        toApple = feed
        let converter = AudioConverter(to: apple.format)
        microphone.attach { [weak self] samples in
            let level = Microphone.level(of: samples)
            Task { @MainActor in self?.onLevel(level) }
            if let buffer = SpeechAudio.buffer(samples), let converted = converter.convert(buffer) {
                feed.yield(AnalyzerInput(buffer: converted))
            }
        }

        let drafting = drafting
        let transcriber = Self.transcriber(apple.locale)
        results = Task {
            do {
                for try await result in transcriber.results {
                    let text = String(result.text.characters)
                    if result.isFinal {
                        final += text
                        partial = ""
                    } else {
                        partial = text
                    }
                    drafting ? onText("", final + partial) : onText(final, partial)
                }
            } catch {
                Self.log.error("Transcription failed: \(error.localizedDescription, privacy: .public)")
            }
        }
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        self.analyzer = analyzer
        try await analyzer.start(inputSequence: audio)
    }
}
