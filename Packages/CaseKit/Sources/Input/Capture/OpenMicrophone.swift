import AVFoundation
import os

public final class OpenMicrophone {
    public static let shared = OpenMicrophone()

    static let bluetoothBurst = Duration.seconds(20)
    static let playingCheck = Duration.milliseconds(500)

    private static let log = Logger(subsystem: "com.manav.case", category: "voice")

    private struct Shared {
        var capture = DictationCapture()
        var toParakeet = AudioConverter(to: SpeechAudio.format)
        var listeners: [Listener] = []
        var subscribers: [UUID: Microphone.Handler] = [:]
    }

    private struct Listener {
        var hear: @Sendable (ArraySlice<Float>) -> Void
        var fed = 0
    }

    private let shared = OSAllocatedUnfairLock(uncheckedState: Shared())
    private var microphone: Microphone?
    private var deviceWatch: InputDevice.Watch?
    private var bluetoothClose: Task<Void, Never>?
    private var dictating = false
    private var subscriberCount = 0

    private init() {}

    public func start() {
        guard deviceWatch == nil else { return }
        deviceWatch = InputDevice.watch { Task { @MainActor in OpenMicrophone.shared.inputChanged() } }
        if mayStayOpen { open() }
    }

    public func stop() {
        deviceWatch = nil
        close()
    }

    // MARK: Dictation

    func begin(pressedAt reported: Double) {
        let now = hostSeconds()
        let pressedAt = (0...1).contains(now - reported) ? reported : now
        if pressedAt != reported { Self.log.error("The press time was off by \(now - reported, privacy: .public) s, so it starts now") }
        bluetoothClose?.cancel()
        dictating = true
        if microphone == nil, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized { open() }
        let kept = shared.withLockUnchecked { shared in
            shared.capture.start(aheadOfAudioAt: CaptureInstant(seconds: pressedAt))
            shared.listeners = []
            return shared.capture.recording?.samples.count ?? 0
        }
        let late = Int((hostSeconds() - pressedAt) * 1_000)
        Self.log.info("Dictation began \(late, privacy: .public) ms after the press, with \(kept / 16, privacy: .public) ms already heard")
    }

    func openForDictation() {
        if microphone == nil { open() }
    }

    func attach(_ listener: @escaping @Sendable (ArraySlice<Float>) -> Void) {
        shared.withLockUnchecked { shared in
            shared.listeners.append(Listener(hear: listener))
            Self.feed(&shared)
        }
    }

    func end(releasedAt: Double) async -> DictationCapture.Finish {
        let released = CaptureInstant(seconds: releasedAt)
        var tail = DictationCapture.postReleaseTail
        while true {
            let decision = shared.withLockUnchecked { $0.capture.releaseTail(endedAt: released) }
            if case .through(let decided) = decision {
                tail = decided
                break
            }
            let deadline = released + decision.bound + DictationCapture.tailDeliveryGrace
            if CaptureInstant(seconds: hostSeconds()) >= deadline {
                tail = decision.bound
                break
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        let finish = shared.withLockUnchecked { shared in
            shared.listeners = []
            return shared.capture.finish(endedAt: released, tail: tail)
        }
        dictationEnded()
        return finish
    }

    func cancel() {
        shared.withLockUnchecked { shared in
            shared.capture.cancel()
            shared.listeners = []
        }
        dictationEnded()
    }

    private func dictationEnded() {
        dictating = false
        closeBluetoothLater()
    }

    // MARK: Other listeners

    public func subscribe(_ handler: @escaping Microphone.Handler) -> Subscription {
        let id = UUID()
        bluetoothClose?.cancel()
        shared.withLockUnchecked { $0.subscribers[id] = handler }
        subscriberCount += 1
        if microphone == nil { open() }
        return Subscription { [weak self] in
            guard let self else { return }
            shared.withLockUnchecked { _ = $0.subscribers.removeValue(forKey: id) }
            subscriberCount -= 1
            closeBluetoothLater()
        }
    }

    public final class Subscription {
        private var end: (() -> Void)?

        init(_ end: @escaping () -> Void) {
            self.end = end
        }

        public func cancel() {
            end?()
            end = nil
        }

        deinit {
            MainActor.assumeIsolated { cancel() }
        }
    }

    // MARK: Opening and closing

    private var inUse: Bool { dictating || subscriberCount > 0 }

    private var mayStayOpen: Bool {
        AVCaptureDevice.authorizationStatus(for: .audio) == .authorized && !InputDevice.isBluetooth
    }

    private func open() {
        close()
        let shared = shared
        do {
            let microphone = try Microphone { buffer, heard in
                Self.ingest(buffer, heard: heard, into: shared)
            } onFailure: {
                Task { @MainActor in OpenMicrophone.shared.failed() }
            }
            microphone.start()
            self.microphone = microphone
            Self.log.info("The microphone is open")
        } catch {
            Self.log.error("The microphone didn't open: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func close() {
        guard let microphone else { return }
        microphone.stop()
        self.microphone = nil
        shared.withLockUnchecked { $0.capture.forgetTimeline() }
        Self.log.info("The microphone is closed")
    }

    private func inputChanged() {
        guard microphone != nil || inUse else { return }
        if inUse || mayStayOpen { open() } else { close() }
    }

    private func failed() {
        Self.log.error("The microphone stopped by itself")
        close()
        if inUse || mayStayOpen { open() }
    }

    private func closeBluetoothLater() {
        bluetoothClose?.cancel()
        guard microphone != nil, !inUse, !mayStayOpen else { return }
        bluetoothClose = Task {
            let deadline = ContinuousClock.now + Self.bluetoothBurst
            while ContinuousClock.now < deadline, !InputDevice.othersArePlaying {
                try? await Task.sleep(for: Self.playingCheck)
                if Task.isCancelled { return }
            }
            if !inUse { close() }
        }
    }

    // MARK: Audio

    private nonisolated static func ingest(_ buffer: AVAudioPCMBuffer, heard: Double?,
                                           into shared: OSAllocatedUnfairLock<Shared>) {
        let started = heard ?? hostSeconds() - Double(buffer.frameLength) / buffer.format.sampleRate
        let through = CaptureInstant(seconds: started + Double(buffer.frameLength) / buffer.format.sampleRate)
        let subscribers = shared.withLockUnchecked { shared -> [Microphone.Handler] in
            if let converted = shared.toParakeet.convert(buffer) {
                shared.capture.ingest(SpeechAudio.samples(converted), capturedThrough: through)
                feed(&shared)
            }
            return Array(shared.subscribers.values)
        }
        for subscriber in subscribers { subscriber(buffer, heard) }
    }

    private nonisolated static func feed(_ shared: inout Shared) {
        guard !shared.listeners.isEmpty, let samples = shared.capture.recording?.samples else { return }
        for index in shared.listeners.indices where samples.count > shared.listeners[index].fed {
            shared.listeners[index].hear(samples[shared.listeners[index].fed...])
            shared.listeners[index].fed = samples.count
        }
    }
}
