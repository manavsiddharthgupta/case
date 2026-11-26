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
        let microphone = try Microphone(format: model.format, feed: feed) { [weak self] level in
            Task { @MainActor in self?.onLevel(level) }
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

/// Reads the microphone alone through AVCaptureSession. AVAudioEngine pairs the mic with the
/// speakers, and that pairing breaks when Bluetooth headphones switch modes, so it isn't used.
private nonisolated final class Microphone: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "case.microphone")
    private let format: AVAudioFormat
    private let feed: AsyncStream<AnalyzerInput>.Continuation
    private let onLevel: @Sendable (Double) -> Void
    private var converter: AVAudioConverter?

    init(format: AVAudioFormat, feed: AsyncStream<AnalyzerInput>.Continuation, onLevel: @escaping @Sendable (Double) -> Void) throws {
        guard let device = AVCaptureDevice.default(for: .audio) else { throw SpeechInput.Failure.noMicrophone }
        let input = try AVCaptureDeviceInput(device: device)
        let output = AVCaptureAudioDataOutput()
        self.format = format
        self.feed = feed
        self.onLevel = onLevel
        super.init()

        output.setSampleBufferDelegate(self, queue: queue)
        session.beginConfiguration()
        guard session.canAddInput(input), session.canAddOutput(output) else { throw SpeechInput.Failure.noMicrophone }
        session.addInput(input)
        session.addOutput(output)
        session.commitConfiguration()
    }

    func start() {
        queue.async { self.session.startRunning() }
    }

    func stop() {
        queue.sync { session.stopRunning() }
        feed.finish()
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = Self.pcm(sampleBuffer) else { return }
        onLevel(Self.level(of: buffer))
        if let converted = convert(buffer) { feed.yield(AnalyzerInput(buffer: converted)) }
    }

    private static func pcm(_ sampleBuffer: CMSampleBuffer) -> AVAudioPCMBuffer? {
        guard let description = sampleBuffer.formatDescription else { return nil }
        let format = AVAudioFormat(cmAudioFormatDescription: description)
        let frames = AVAudioFrameCount(sampleBuffer.numSamples)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames) else { return nil }
        buffer.frameLength = frames
        let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(sampleBuffer, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList)
        return status == noErr ? buffer : nil
    }

    private func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if buffer.format == format { return buffer }
        if converter?.inputFormat != buffer.format { converter = AVAudioConverter(from: buffer.format, to: format) }
        guard let converter else { return nil }

        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * format.sampleRate / buffer.format.sampleRate) + 1
        guard let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var given = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if given {
                status.pointee = .noDataNow
                return nil
            }
            given = true
            status.pointee = .haveData
            return buffer
        }
        return error == nil && output.frameLength > 0 ? output : nil
    }

    /// Loudness in decibels mapped so speech sits mid-range: -50 dB is silent, -5 dB is loud.
    private static func level(of buffer: AVAudioPCMBuffer) -> Double {
        let count = Int(buffer.frameLength)
        guard count > 0 else { return 0 }
        var power: Float = 0
        if let samples = buffer.floatChannelData?[0] {
            for index in 0..<count { power += samples[index] * samples[index] }
        } else if let samples = buffer.int16ChannelData?[0] {
            for index in 0..<count { power += pow(Float(samples[index]) / Float(Int16.max), 2) }
        }
        let decibels = 10 * log10(max(power / Float(count), 1e-10))
        return Double(min(max((decibels + 50) / 45, 0), 1))
    }
}
