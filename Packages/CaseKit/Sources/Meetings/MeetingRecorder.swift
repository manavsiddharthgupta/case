@preconcurrency import AVFoundation
import Foundation
import Input
import os

/// Records one meeting at a time: the mic, and on a call the call app's sound, each turned into lines of text on the
/// meeting's clock and saved as they're heard. Pausing stops listening altogether; each stretch between pauses is
/// heard and written down on its own.
@MainActor
public final class MeetingRecorder {
    public enum State: Equatable, Sendable {
        case idle, recording, paused
    }

    public enum Failure: LocalizedError {
        case microphoneDenied, alreadyRecording

        public var errorDescription: String? {
            switch self {
            case .microphoneDenied: "Case needs the microphone to take meeting notes. Allow it in System Settings → Privacy & Security."
            case .alreadyRecording: "A meeting is already being recorded."
            }
        }
    }

    nonisolated static let log = Logger(subsystem: "com.manav.case", category: "meetings")
    /// How long the call's side can bring nothing but silence, while the user talks, before it may be System Audio
    /// Recording being off. Waiting alone in a call is silent too, so it's a while.
    static let silenceBeforeWarning: TimeInterval = 75

    public private(set) var state = State.idle
    public private(set) var meeting: MeetingRecord?
    /// When the meeting started, for the notch's timer.
    public var started: Date? { meeting?.started }

    private let store: MeetingStore
    private let lines: LineWriter
    private let prepareSpeech: () async throws -> MeetingSpeech
    private var speech: MeetingSpeech?
    /// When the meeting started, in seconds on the host clock, which both sides' sound is stamped with.
    private var clockStart: Double = 0
    private var sources: [String] = []
    private var mic: Microphone?
    private var callSound: AppAudio?
    private var listeners: [SideListener] = []
    private var stretchStarted: Date?
    private var pausedAt: Double?
    private var asideStart: Double?

    /// Keeps the call's sound from the speakers, for tests that shouldn't be heard.
    private let mutesCallSound: Bool

    public init(store: MeetingStore = MeetingStore(), mutesCallSound: Bool = false,
                prepareSpeech: @escaping () async throws -> MeetingSpeech = MeetingSpeech.prepare) {
        self.store = store
        self.mutesCallSound = mutesCallSound
        lines = LineWriter(store: store)
        self.prepareSpeech = prepareSpeech
    }

    /// Starts a meeting: a call, hearing `sources` as everyone else, or one in a room, heard through the mic alone.
    public func start(_ kind: MeetingRecord.Kind, app: String? = nil, sources: [String] = []) async throws -> MeetingRecord {
        guard state == .idle else { throw Failure.alreadyRecording }
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw Failure.microphoneDenied }
        if speech == nil { speech = try await prepareSpeech() }
        let record = MeetingRecord(kind: kind, app: app, started: .now)
        try store.create(record)
        meeting = record
        lines.reset()
        self.sources = sources
        clockStart = hostSeconds()
        state = .recording
        do {
            try await startStretch()
        } catch {
            await stopStretch()
            state = .idle
            meeting = nil
            store.delete(record.id)
            throw error
        }
        Self.log.info("Meeting started: \(kind.rawValue, privacy: .public), \(app ?? "room", privacy: .public)")
        return record
    }

    /// Stops listening to anything, the mic included, until `resume`.
    public func pause() async {
        guard state == .recording else { return }
        state = .paused
        pausedAt = now
        await stopStretch()
    }

    public func resume() async throws {
        guard state == .paused, var meeting else { return }
        if let pausedAt {
            meeting.pauses.append(pausedAt ... max(pausedAt, now))
            self.meeting = meeting
            try? store.save(meeting)
        }
        pausedAt = nil
        state = .recording
        try await startStretch()
    }

    /// Ends the meeting: the last words are written down and it's marked over. Returns it, or nil if none was going.
    @discardableResult
    public func stop() async -> MeetingRecord? {
        guard state != .idle, var meeting else { return nil }
        if state == .paused, let pausedAt { meeting.pauses.append(pausedAt ... max(pausedAt, now)) }
        if let asideStart { meeting.asides.append(asideStart ... max(asideStart, now)) }
        state = .idle
        await stopStretch()
        await lines.flush()
        meeting.ended = .now
        try? store.save(meeting)
        self.meeting = nil
        pausedAt = nil
        asideStart = nil
        Self.log.info("Meeting ended after \(Int(meeting.ended!.timeIntervalSince(meeting.started)), privacy: .public) seconds")
        return meeting
    }

    /// The user is asking Case something with ⌥⌘: what the mic hears until `asideEnded` was for Case.
    public func asideBegan() {
        guard state == .recording, asideStart == nil else { return }
        asideStart = now
    }

    public func asideEnded() {
        guard let asideStart, var meeting else { return }
        meeting.asides.append(asideStart ... max(asideStart, now))
        self.meeting = meeting
        self.asideStart = nil
        try? store.save(meeting)
    }

    /// The call's sound starts over, as when the speakers change: the tap follows the speakers it was made for.
    public func restartCallSound(sources: [String]? = nil) async {
        if let sources { self.sources = sources }
        guard state == .recording, meeting?.kind == .call else { return }
        await stopStretch()
        try? await startStretch()
    }

    /// On a call, the other side has brought nothing but silence for a while though the user has been talking, which
    /// is what System Audio Recording being off sounds like.
    public var callSoundSeemsBlocked: Bool {
        guard state == .recording, let stretchStarted, Date.now.timeIntervalSince(stretchStarted) > Self.silenceBeforeWarning,
              let them = listeners.first(where: { $0.side == .them }) else { return false }
        return !them.hasHeardSound && lines.hasHeard(.you)
    }

    /// How loud the meeting is right now, whichever side is louder, 0 to 1, for the notch's bars.
    public var level: Double {
        state == .recording ? listeners.map(\.level).max() ?? 0 : 0
    }

    /// How long the call's side has brought only silence since it last started, or nil once it's heard something.
    public var callSoundSilentFor: TimeInterval? {
        guard state == .recording, let stretchStarted, let them = listeners.first(where: { $0.side == .them }),
              !them.hasHeardSound else { return nil }
        return Date.now.timeIntervalSince(stretchStarted)
    }

    /// Seconds into the meeting.
    private var now: Double { hostSeconds() - clockStart }

    private func startStretch() async throws {
        guard let meeting, let speech else { return }
        let folder = store.audioFolder(meeting.id)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let lines = lines
        let onLine: @Sendable (TranscriptLine) -> Void = { line in lines.add(line, to: meeting.id) }
        let mine = try await SideListener(side: meeting.kind == .call ? .you : .room, speech: speech, meetingStart: clockStart,
                                          audioFolder: folder, onLine: onLine)
        listeners = [mine]
        let mic = try Microphone { buffer, heard in mine.take(buffer, heard: heard) }
        self.mic = mic
        mic.start()
        if meeting.kind == .call, !sources.isEmpty {
            let theirs = try await SideListener(side: .them, speech: speech, meetingStart: clockStart, audioFolder: folder, onLine: onLine)
            listeners.append(theirs)
            let sound = try AppAudio(.apps(sources), muted: mutesCallSound) { buffer, heard in theirs.take(buffer, heard: heard) }
            callSound = sound
            try sound.start()
        }
        stretchStarted = .now
    }

    private func stopStretch() async {
        mic?.stop()
        mic = nil
        callSound?.stop()
        callSound = nil
        let finishing = listeners
        listeners = []
        for listener in finishing { await listener.finish() }
        stretchStarted = nil
    }
}

/// Saves lines one at a time, in the order they come, from whichever side heard them.
nonisolated final class LineWriter: @unchecked Sendable {
    private let store: MeetingStore
    private let queue = DispatchQueue(label: "case.meeting.lines")
    private let heard = OSAllocatedUnfairLock<Set<TranscriptLine.Side>>(initialState: [])

    /// Whether anything's been said on this side yet.
    func hasHeard(_ side: TranscriptLine.Side) -> Bool {
        heard.withLock { $0.contains(side) }
    }

    init(store: MeetingStore) {
        self.store = store
    }

    func add(_ line: TranscriptLine, to id: String) {
        heard.withLock { _ = $0.insert(line.side) }
        queue.async { [store] in
            do {
                try store.append(line, to: id)
            } catch {
                MeetingRecorder.log.error("A meeting line couldn't be saved: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// A new meeting: nothing heard on either side yet.
    func reset() {
        heard.withLock { $0 = [] }
    }

    /// Waits for every line so far to reach the disk.
    func flush() async {
        await withCheckedContinuation { done in queue.async { done.resume() } }
    }
}
