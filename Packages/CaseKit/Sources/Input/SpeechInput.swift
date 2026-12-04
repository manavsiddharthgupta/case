import AVFoundation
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

    static let log = Logger(subsystem: "com.manav.case", category: "voice")

    public var onText: (String) -> Void = { _ in }
    public var onLevel: (Double) -> Void = { _ in }

    private var model: (locale: Locale, format: AVAudioFormat)?
    private var starting: Task<Void, any Error>?
    private var microphone: Microphone?
    private var analyzer: SpeechAnalyzer?
    private var results: Task<Void, Never>?
    private var final = ""
    private var partial = ""

    public init() {}

    /// Gets Apple's speech model and the audio format ready ahead of time, so the first words aren't lost.
    public func prepare() async throws {
        if model != nil { return }
        var locale = await SpeechTranscriber.supportedLocale(equivalentTo: .current)
        if locale == nil { locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US")) }
        guard let locale else { throw Failure.unsupported }

        let transcriber = Self.transcriber(locale)
        if let download = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
            try await download.downloadAndInstall()
        }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else { throw Failure.unsupported }
        model = (locale, format)
    }

    public func start() {
        final = ""
        partial = ""
        starting = Task { try await begin() }
    }

    public func stop() async throws -> String {
        defer { clear() }
        try await starting?.value
        microphone?.stop()
        try await analyzer?.finalizeAndFinishThroughEndOfInput()
        await results?.value
        return (final + partial).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public func cancel() {
        starting?.cancel()
        microphone?.stop()
        if let analyzer { Task { await analyzer.cancelAndFinishNow() } }
        clear()
    }

    private func clear() {
        onLevel(0)
        starting = nil
        microphone = nil
        analyzer = nil
        results = nil
    }

    private static func transcriber(_ locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
    }

    private func begin() async throws {
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw Failure.microphoneDenied }
        try await prepare()
        guard let model else { return }
        try Task.checkCancellation()

        let (audio, feed) = AsyncStream.makeStream(of: AnalyzerInput.self)
        let converter = AudioConverter(to: model.format)
        let microphone = try Microphone { [weak self] buffer, _ in
            let level = Microphone.level(of: buffer)
            Task { @MainActor in self?.onLevel(level) }
            if let converted = converter.convert(buffer) { feed.yield(AnalyzerInput(buffer: converted)) }
        } onStop: {
            feed.finish()
        }
        microphone.start()
        self.microphone = microphone

        let transcriber = Self.transcriber(model.locale)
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
                    onText(final + partial)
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

