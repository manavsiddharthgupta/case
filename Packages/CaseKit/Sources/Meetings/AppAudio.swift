@preconcurrency import AVFoundation
import CoreAudio
import Foundation

/// The sound one app is playing, like a call's other side, taken as it goes to the speakers. It goes on playing as
/// usual; Case only gets a copy. Apps are named by bundle ID, so a helper that restarts mid-call, as Chrome's do,
/// is picked up again. macOS asks once for System Audio Recording; with it off, the copy is silence.
public nonisolated final class AppAudio: @unchecked Sendable {
    public enum Failure: LocalizedError {
        case couldntTap(OSStatus)
        case couldntListen(OSStatus)

        public var errorDescription: String? {
            switch self {
            case .couldntTap(let status): "Case couldn't listen to the call's sound (\(status))."
            case .couldntListen(let status): "Case couldn't start listening to the call's sound (\(status))."
            }
        }
    }

    public typealias Handler = @Sendable (_ buffer: AVAudioPCMBuffer, _ heard: Double?) -> Void

    public let format: AVAudioFormat
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var deviceID = AudioObjectID(kAudioObjectUnknown)
    private var procID: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "case.meeting.app-audio", qos: .userInitiated)

    /// The apps to hear: by bundle ID, which follows their helpers, or one process, for a tool without one.
    public enum Source: Sendable {
        case apps([String])
        case process(pid_t)
    }

    /// `muted` keeps the app's sound from the speakers too, for tests that shouldn't be heard.
    public init(_ source: Source, muted: Bool = false, handler: @escaping Handler) throws {
        let description: CATapDescription
        switch source {
        case .apps(let bundleIDs):
            description = CATapDescription(stereoMixdownOfProcesses: [])
            description.bundleIDs = bundleIDs
            description.isProcessRestoreEnabled = true
        case .process(let pid):
            guard let object = Self.processObject(pid) else { throw Failure.couldntTap(kAudioHardwareBadObjectError) }
            description = CATapDescription(stereoMixdownOfProcesses: [object])
        }
        description.muteBehavior = muted ? .muted : .unmuted
        description.isPrivate = true
        description.name = "Case meeting"

        var tap = AudioObjectID(kAudioObjectUnknown)
        var status = AudioHardwareCreateProcessTap(description, &tap)
        guard status == noErr else { throw Failure.couldntTap(status) }
        tapID = tap

        var address = AudioProcesses.address(kAudioTapPropertyFormat)
        var stream = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        status = AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &stream)
        guard status == noErr, let format = AVAudioFormat(streamDescription: &stream) else {
            AudioHardwareDestroyProcessTap(tap)
            throw Failure.couldntTap(status)
        }
        self.format = format

        // The tap is read through a private device of its own, clocked by the speakers the sound goes to.
        var settings: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Case meeting",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: description.uuid.uuidString]],
        ]
        if let output = AudioProcesses.defaultOutputUID() {
            settings[kAudioAggregateDeviceMainSubDeviceKey] = output
            settings[kAudioAggregateDeviceSubDeviceListKey] = [[kAudioSubDeviceUIDKey: output]]
        }
        var device = AudioObjectID(kAudioObjectUnknown)
        status = AudioHardwareCreateAggregateDevice(settings as CFDictionary, &device)
        guard status == noErr else {
            AudioHardwareDestroyProcessTap(tap)
            throw Failure.couldntTap(status)
        }
        deviceID = device

        var proc: AudioDeviceIOProcID?
        status = AudioDeviceCreateIOProcIDWithBlock(&proc, device, queue) { [format] _, input, time, _, _ in
            guard let copy = Self.copy(input, format: format) else { return }
            let heard = time.pointee.mFlags.contains(.hostTimeValid)
                ? Double(AudioConvertHostTimeToNanos(time.pointee.mHostTime)) / 1_000_000_000 : nil
            handler(copy, heard)
        }
        guard status == noErr, let proc else {
            stop()
            throw Failure.couldntTap(status)
        }
        procID = proc
    }

    public func start() throws {
        guard let procID else { return }
        let status = AudioDeviceStart(deviceID, procID)
        guard status == noErr else { throw Failure.couldntListen(status) }
    }

    /// Stops and takes everything apart. Safe to call more than once.
    public func stop() {
        if let procID {
            AudioDeviceStop(deviceID, procID)
            AudioDeviceDestroyIOProcID(deviceID, procID)
            self.procID = nil
        }
        if deviceID != kAudioObjectUnknown {
            AudioHardwareDestroyAggregateDevice(deviceID)
            deviceID = AudioObjectID(kAudioObjectUnknown)
        }
        if tapID != kAudioObjectUnknown {
            AudioHardwareDestroyProcessTap(tapID)
            tapID = AudioObjectID(kAudioObjectUnknown)
        }
    }

    deinit {
        stop()
    }

    /// The sound handed over is only valid during the call, so it's copied out.
    private static func copy(_ list: UnsafePointer<AudioBufferList>, format: AVAudioFormat) -> AVAudioPCMBuffer? {
        guard let borrowed = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: list, deallocator: nil),
              borrowed.frameLength > 0,
              let copy = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: borrowed.frameLength) else { return nil }
        copy.frameLength = borrowed.frameLength
        let source = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: borrowed.audioBufferList))
        let target = UnsafeMutableAudioBufferListPointer(copy.mutableAudioBufferList)
        for (from, to) in zip(source, target) {
            guard let data = from.mData, let into = to.mData else { continue }
            memcpy(into, data, Int(min(from.mDataByteSize, to.mDataByteSize)))
        }
        return copy
    }

    private static func processObject(_ pid: pid_t) -> AudioObjectID? {
        var address = AudioProcesses.address(kAudioHardwarePropertyTranslatePIDToProcessObject)
        var pid = pid
        var object = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, UInt32(MemoryLayout<pid_t>.size), &pid, &size, &object)
        return status == noErr && object != kAudioObjectUnknown ? object : nil
    }

}
