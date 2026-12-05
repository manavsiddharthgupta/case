@preconcurrency import AVFoundation
import Foundation
import Input
import os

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
    static let silenceBeforeWarning: TimeInterval = 75

    public private(set) var state = State.idle
    public private(set) var meeting: MeetingRecord?
    public var started: Date? { meeting?.started }

    private let store: MeetingStore
    private let lines: LineWriter
    private let prepareSpeech: () async throws -> MeetingSpeech
    private var speech: MeetingSpeech?
    private var clockStart: Double = 0
    private var sources: [String] = []
    private var mic: OpenMicrophone.Subscription?
    private var callSound: AppAudio?
    private var listeners: [SideListener] = []
    private var rereads: [SideListener.Reread] = []
    private var stretchStarted: Date?
    private var pausedAt: Double?
    private var asideStart: Double?

    private let mutesCallSound: Bool

    public init(store: MeetingStore = MeetingStore(), mutesCallSound: Bool = false,
                prepareSpeech: @escaping () async throws -> MeetingSpeech = MeetingSpeech.prepare) {
        self.store = store
        self.mutesCallSound = mutesCallSound
        lines = LineWriter(store: store)
        self.prepareSpeech = prepareSpeech
    }

    public func start(_ kind: MeetingRecord.Kind, app: String? = nil, sources: [String] = []) async throws -> MeetingRecord {
        guard state == .idle else { throw Failure.alreadyRecording }
        guard await AVCaptureDevice.requestAccess(for: .audio) else { throw Failure.microphoneDenied }
        if speech == nil || speech?.locale != nil && MeetingReader.isAvailable { speech = try await prepareSpeech() }
        let record = MeetingRecord(kind: kind, app: app, started: .now)
        try store.create(record)
        meeting = record
        lines.reset()
        rereads = []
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

    @discardableResult
    public func stop() async -> MeetingRecord? {
        guard state != .idle, var meeting else { return nil }
        if state == .paused, let pausedAt { meeting.pauses.append(pausedAt ... max(pausedAt, now)) }
        if let asideStart { meeting.asides.append(asideStart ... max(asideStart, now)) }
        state = .idle
        await stopStretch()
        await lines.flush()
        await readAgain(meeting.id)
        meeting.ended = .now
        try? store.save(meeting)
        self.meeting = nil
        pausedAt = nil
        asideStart = nil
        Self.log.info("Meeting ended after \(Int(meeting.ended!.timeIntervalSince(meeting.started)), privacy: .public) seconds")
        return meeting
    }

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

    public func restartCallSound(sources: [String]? = nil) async {
        if let sources { self.sources = sources }
        guard state == .recording, meeting?.kind == .call else { return }
        await stopStretch()
        try? await startStretch()
    }

    public var callSoundSeemsBlocked: Bool {
        guard state == .recording, let stretchStarted, Date.now.timeIntervalSince(stretchStarted) > Self.silenceBeforeWarning,
              let them = listeners.first(where: { $0.side == .them }) else { return false }
        return !them.hasHeardSound && lines.hasHeard(.you)
    }

    public var level: Double {
        state == .recording ? listeners.map(\.level).max() ?? 0 : 0
    }

    public var callSoundSilentFor: TimeInterval? {
        guard state == .recording, let stretchStarted, let them = listeners.first(where: { $0.side == .them }),
              !them.hasHeardSound else { return nil }
        return Date.now.timeIntervalSince(stretchStarted)
    }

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
        mic = OpenMicrophone.shared.subscribe { buffer, heard in mine.take(buffer, heard: heard) }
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
        mic?.cancel()
        mic = nil
        callSound?.stop()
        callSound = nil
        let finishing = listeners
        listeners = []
        for listener in finishing {
            if let reread = await listener.finish() { rereads.append(reread) }
        }
        stretchStarted = nil
    }

    private func readAgain(_ id: String) async {
        let parts = rereads
        rereads = []
        for part in parts {
            let started = ContinuousClock.now
            guard let heard = await SideListener.reread(part) else { continue }
            await lines.replace(part.side, from: part.start, to: part.end, with: heard, in: id)
            Self.log.info("Read \(Int(part.end - part.start), privacy: .public) s of the meeting again in \(started.duration(to: .now), privacy: .public)")
        }
    }
}

nonisolated final class LineWriter: @unchecked Sendable {
    private let store: MeetingStore
    private let queue = DispatchQueue(label: "case.meeting.lines")
    private let heard = OSAllocatedUnfairLock<Set<TranscriptLine.Side>>(initialState: [])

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

    func reset() {
        heard.withLock { $0 = [] }
    }

    func replace(_ side: TranscriptLine.Side, from start: Double, to end: Double, with fresh: [TranscriptLine], in id: String) async {
        await withCheckedContinuation { done in
            queue.async { [store] in
                let kept = store.lines(id).filter { $0.side != side || $0.start < start || $0.start > end }
                let merged = (kept + fresh).sorted { $0.start < $1.start }
                do {
                    try store.replaceLines(merged, of: id)
                } catch {
                    MeetingRecorder.log.error("A meeting's lines couldn't be replaced: \(error.localizedDescription, privacy: .public)")
                }
                done.resume()
            }
        }
    }

    func flush() async {
        await withCheckedContinuation { done in queue.async { done.resume() } }
    }
}
