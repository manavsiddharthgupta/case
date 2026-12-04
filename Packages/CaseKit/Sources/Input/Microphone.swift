import AVFoundation
import CoreMedia

/// Reads the microphone alone through AVCaptureSession. AVAudioEngine pairs the mic with the speakers, and that
/// pairing breaks when Bluetooth headphones switch modes, so it isn't used. Each buffer arrives as the mic made it,
/// with when it was heard, in seconds on the Mac's host clock; the format can change mid-way, as when headphones are
/// plugged in.
public nonisolated final class Microphone: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate, @unchecked Sendable {
    public typealias Handler = @Sendable (_ buffer: AVAudioPCMBuffer, _ heard: Double?) -> Void

    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "case.microphone")
    private let handler: Handler
    private let onStop: @Sendable () -> Void

    public init(_ handler: @escaping Handler, onStop: @escaping @Sendable () -> Void = {}) throws {
        guard let device = AVCaptureDevice.default(for: .audio) else { throw SpeechInput.Failure.noMicrophone }
        let input = try AVCaptureDeviceInput(device: device)
        let output = AVCaptureAudioDataOutput()
        self.handler = handler
        self.onStop = onStop
        super.init()

        output.setSampleBufferDelegate(self, queue: queue)
        session.beginConfiguration()
        guard session.canAddInput(input), session.canAddOutput(output) else { throw SpeechInput.Failure.noMicrophone }
        session.addInput(input)
        session.addOutput(output)
        session.commitConfiguration()
    }

    public func start() {
        queue.async { self.session.startRunning() }
    }

    public func stop() {
        queue.sync { session.stopRunning() }
        onStop()
    }

    public func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let buffer = Self.pcm(sampleBuffer) else { return }
        let time = sampleBuffer.presentationTimeStamp
        handler(buffer, time.isValid ? time.seconds : nil)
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

    /// Loudness in decibels mapped so speech sits mid-range: -50 dB is silent, -5 dB is loud.
    public static func level(of buffer: AVAudioPCMBuffer) -> Double {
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

/// Now, in seconds on the Mac's host clock: the clock the mic's and other apps' sound are stamped with.
public nonisolated func hostSeconds() -> Double {
    CMClockGetTime(CMClockGetHostTimeClock()).seconds
}

/// Turns audio into one fixed format, following the source when its format changes.
public nonisolated final class AudioConverter: @unchecked Sendable {
    public let format: AVAudioFormat
    private var converter: AVAudioConverter?

    public init(to format: AVAudioFormat) {
        self.format = format
    }

    public func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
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
}
