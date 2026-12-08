import AppKit
import Brain
import CaseCore
import Hands
import Meetings
import NotchUI
import os

@MainActor
final class MeetingTaker {
    private static let log = Logger(subsystem: "com.manav.case", category: "meetings")
    private static let lookEvery = Duration.seconds(2)
    static let offerWaits = Duration.seconds(60)

    static let writingShows = Duration.seconds(90)
    static let previewStays = Duration.seconds(30)

    private let model: NotchModel
    private let recorder = MeetingRecorder()
    let store = MeetingStore()
    private let voices = Speakers()
    private let ask: NotesWriter.Ask = { try await ClaudeCLI.complete($0, instructions: $1, model: "sonnet", timeout: .seconds(300)) }
    private var writing: Task<Void, Never>?
    private(set) var writingID: String?
    private var previewTimeout: Task<Void, Never>?
    private var reminding: Set<String> = []
    private var watch = CallWatch()
    private var looking: Task<Void, Never>?
    private var changing: Task<Void, Never>?
    private var outputDevice: String?
    private var warnedBlocked = false
    private var retriedSilence = false
    private var pausedForSleep = false
    private var offered: CallApps.Seen?
    private var offerTimeout: Task<Void, Never>?
    private var levels: Task<Void, Never>?
    var onHint: (String) -> Bool = { _ in false }
    var onChange: () -> Void = {}
    var onNotesChange: () -> Void = {}

    init(model: NotchModel) {
        self.model = model
    }

    func start() {
        let interrupted = store.finishInterrupted()
        if !interrupted.isEmpty { Self.log.info("Closed \(interrupted.count, privacy: .public) interrupted meetings") }
        store.deleteLeftoverAudio()
        for record in store.waitingForNotes().reversed() { writeNotes(record, inNotch: false) }
        model.onMeetingPause = { [weak self] in self?.pause() }
        model.onMeetingResume = { [weak self] in self?.resume() }
        model.onMeetingStop = { [weak self] in self?.stopByUser() }
        model.onOfferTake = { [weak self] in self?.takeOffer() }
        model.onOfferDismiss = { [weak self] in self?.declineOffer() }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.sleeping() }
        }
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.woke() }
        }
        looking = Task { [weak self] in
            while !Task.isCancelled {
                await self?.look()
                try? await Task.sleep(for: Self.lookEvery)
            }
        }
    }

    // MARK: Calls

    private func look() async {
        var calls = await Task.detached { CallApps.seen(AudioProcesses.current(), titles: WindowTitles.of(bundleID:)) }.value
        if let index = calls.firstIndex(where: { $0.app == "com.google.Chrome" && !$0.showsCall && $0.usesMic }),
           let name = CallApps.service(calls[index], inTabs: await chromeAddresses()) {
            calls[index].name = name
            calls[index].showsCall = true
        }
        switch watch.update(calls, at: .now) {
        case .start(let call):
            offer(call)
        case .end:
            withdrawOffer()
            end()
        case nil:
            break
        }
        guard recorder.state == .recording else { return }
        let output = AudioProcesses.defaultOutputUID()
        if let call = watch.call, recorder.meeting?.kind == .call, output != outputDevice || call.sources != currentSources {
            outputDevice = output
            currentSources = call.sources
            changing = after(changing) { [recorder] in await recorder.restartCallSound(sources: call.sources) }
        }
        if let silent = recorder.callSoundSilentFor, silent > 10, !retriedSilence {
            retriedSilence = true
            Self.log.info("The call's sound was silent from the start; starting it over")
            changing = after(changing) { [recorder] in await recorder.restartCallSound() }
        }
        if recorder.callSoundSeemsBlocked, !warnedBlocked {
            warnedBlocked = onHint("Case hasn't heard the other side yet. If people are talking, allow Case in System Settings → Privacy & Security → Screen & System Audio Recording.")
        }
    }

    private var currentSources: [String] = []
    private var chromeTabs: (at: ContinuousClock.Instant, addresses: [String])?

    private func chromeAddresses() async -> [String] {
        if let chromeTabs, ContinuousClock.now - chromeTabs.at < .seconds(10) { return chromeTabs.addresses }
        let addresses = ((try? await Chrome.tabs()) ?? []).map(\.url)
        chromeTabs = (.now, addresses)
        return addresses
    }

    // MARK: The offer

    private func offer(_ call: CallApps.Seen) {
        guard model.recording == nil else { return }
        offered = call
        model.offer = MeetingOffer(app: call.name)
        Self.log.info("Offered notes for \(call.name, privacy: .public)")
        offerTimeout?.cancel()
        offerTimeout = Task { [weak self] in
            try? await Task.sleep(for: Self.offerWaits)
            guard !Task.isCancelled else { return }
            Self.log.info("The offer went unanswered")
            self?.declineOffer()
        }
    }

    func takeOffer() {
        guard let call = offered else { return }
        withdrawOffer()
        begin(.call, name: call.name, sources: watch.call?.sources ?? call.sources)
    }

    private func declineOffer() {
        guard let call = offered else { return }
        withdrawOffer()
        watch.stoppedByUser(at: .now)
        Self.log.info("No notes for this \(call.name, privacy: .public) call")
    }

    private func withdrawOffer() {
        offerTimeout?.cancel()
        offerTimeout = nil
        offered = nil
        model.offer = nil
    }

    var isOffering: Bool { offered != nil }

    // MARK: Meetings in a room

    func takeNotes() {
        guard model.recording == nil else { return }
        declineOffer()
        watch.manualMeeting(true)
        begin(.room, name: Recording.room, sources: [])
    }

    // MARK: Recording

    private func begin(_ kind: MeetingRecord.Kind, name: String, sources: [String]) {
        outputDevice = AudioProcesses.defaultOutputUID()
        currentSources = sources
        warnedBlocked = false
        retriedSilence = false
        model.recording = Recording(name: name, started: .now)
        onChange()
        if case .ready = model.meetingNotes { dismissPreview() }
        levels?.cancel()
        levels = Task { [weak self] in
            while !Task.isCancelled, let self, model.recording != nil {
                let heard = recorder.level
                model.meetingLevel = heard > model.meetingLevel ? heard : model.meetingLevel * 0.7 + heard * 0.3
                try? await Task.sleep(for: .milliseconds(80))
            }
        }
        changing = after(changing) { [weak self, recorder] in
            do {
                let record = try await recorder.start(kind, app: kind == .call ? name : nil, sources: sources)
                self?.model.recording?.started = record.started
                ActivityLog.record("meeting started", ["kind": .string(kind.rawValue), "app": .string(name)])
                self?.onNotesChange()
            } catch MeetingRecorder.Failure.alreadyRecording {
                return
            } catch {
                Self.log.error("A meeting couldn't start: \(error.localizedDescription, privacy: .public)")
                self?.model.recording = nil
                self?.watch.manualMeeting(false)
                if kind == .call { self?.watch.stoppedByUser(at: .now) }
                _ = self?.onHint(error.localizedDescription)
                self?.onChange()
            }
        }
    }

    private func pause() {
        guard var recording = model.recording, !recording.isPaused else { return }
        recording.pausedAt = .now
        model.recording = recording
        changing = after(changing) { [recorder] in await recorder.pause() }
    }

    private func resume() {
        guard var recording = model.recording, let pausedAt = recording.pausedAt else { return }
        recording.pausedFor += Date.now.timeIntervalSince(pausedAt)
        recording.pausedAt = nil
        model.recording = recording
        pausedForSleep = false
        changing = after(changing) { [weak self, recorder] in
            do {
                try await recorder.resume()
            } catch {
                _ = self?.onHint(error.localizedDescription)
            }
        }
    }

    func stopByUser() {
        guard model.recording != nil else { return }
        if recorder.meeting?.kind == .room || watch.call == nil {
            watch.manualMeeting(false)
        } else {
            watch.stoppedByUser(at: .now)
        }
        end()
    }

    private func end() {
        guard model.recording != nil else { return }
        model.recording = nil
        model.meetingLevel = 0
        levels?.cancel()
        pausedForSleep = false
        onChange()
        changing = after(changing) { [weak self, recorder, store] in
            guard let record = await recorder.stop() else { return }
            let lines = store.lines(record.id)
            ActivityLog.record("meeting ended", ["minutes": .number(Double(record.minutes())),
                                                 "lines": .number(Double(lines.count)),
                                                 "their lines": .number(Double(lines.count { $0.side == .them }))])
            self?.writeNotes(record, inNotch: true)
        }
    }

    // MARK: Notes

    private func writeNotes(_ record: MeetingRecord, inNotch: Bool) {
        writing = after(writing) { [weak self] in
            guard let self else { return }
            let lines = store.lines(record.id)
            guard !Transcript.cleaned(lines, asides: record.asides).isEmpty else {
                store.delete(record.id)
                Self.log.info("Nothing was said in a meeting; dropped it")
                if inNotch { _ = onHint("Nothing was heard in that meeting, so there are no notes.") }
                onNotesChange()
                return
            }
            let minutes = record.minutes()
            writingID = record.id
            var stepAside: Task<Void, Never>?
            if inNotch {
                model.meetingNotes = .writing(minutes: minutes)
                stepAside = Task { [weak self] in
                    try? await Task.sleep(for: Self.writingShows)
                    guard !Task.isCancelled, case .writing = self?.model.meetingNotes else { return }
                    self?.model.meetingNotes = nil
                }
            }
            defer { stepAside?.cancel() }
            onNotesChange()
            await findSpeakers(record)
            do {
                let started = ContinuousClock.now
                let notes = try await NotesWriter.write(record, lines: store.lines(record.id), using: ask)
                try store.saveNotes(notes, of: record.id)
                Self.log.info("Wrote notes in \((ContinuousClock.now - started).components.seconds, privacy: .public) s: \(notes.sections.count, privacy: .public) sections, \(notes.actions.count, privacy: .public) actions")
                ActivityLog.record("meeting notes written", ["sections": .number(Double(notes.sections.count)),
                                                             "actions": .number(Double(notes.actions.count))])
                if inNotch {
                    showPreview(MeetingDone(id: record.id, title: notes.title, app: record.app ?? Recording.inPerson, minutes: minutes,
                                            summary: notes.summary))
                }
            } catch {
                Self.log.error("Couldn't write a meeting's notes: \(error.localizedDescription, privacy: .public)")
                if var failed = store.record(record.id) {
                    failed.notesFailed = true
                    try? store.save(failed)
                }
                if inNotch {
                    model.meetingNotes = nil
                    _ = onHint("Case couldn't write the notes for that meeting. Its transcript is on the Meetings page, to try again.")
                }
            }
            writingID = nil
            onNotesChange()
        }
    }

    private func findSpeakers(_ record: MeetingRecord) async {
        guard store.record(record.id)?.speakersFound != true else { return }
        let side = Speakers.side(of: record.kind)
        do {
            let started = ContinuousClock.now
            let segments = try await voices.find(in: store.audioFolder(record.id), side: side)
            let labelled = Speakers.label(store.lines(record.id), side: side, segments: segments)
            try store.replaceLines(labelled, of: record.id)
            let found = Set(labelled.compactMap(\.speaker)).count
            Self.log.info("Told \(found, privacy: .public) speakers apart in \((ContinuousClock.now - started).components.seconds, privacy: .public) s")
        } catch {
            Self.log.error("Couldn't tell the speakers apart: \(error.localizedDescription, privacy: .public)")
        }
        if var done = store.record(record.id) {
            done.speakersFound = true
            try? store.save(done)
        }
        store.deleteAudio(record.id)
    }

    private func showPreview(_ done: MeetingDone) {
        model.meetingNotes = .ready(done)
        previewTimeout?.cancel()
        previewTimeout = Task { [weak self] in
            try? await Task.sleep(for: Self.previewStays)
            guard !Task.isCancelled else { return }
            self?.dismissPreview()
        }
    }

    func dismissPreview() {
        previewTimeout?.cancel()
        previewTimeout = nil
        if case .ready = model.meetingNotes { model.meetingNotes = nil }
    }

    func retryNotes(_ id: String) {
        guard var record = store.record(id), record.notesFailed == true, writingID != id else { return }
        record.notesFailed = nil
        try? store.save(record)
        writeNotes(record, inNotch: false)
    }

    func change(_ id: String, as request: String) async throws -> NotesChange.Outcome {
        guard let record = store.record(id), let notes = store.notes(id) else { throw NotesChange.Failure.gone }
        let transcript = Transcript.readable(store.lines(id), of: record, notes: notes)
        let outcome = try await NotesChange.apply(request, to: notes, of: record, transcript: transcript) {
            try await ClaudeCLI.complete($0, instructions: $1, model: "sonnet", timeout: .seconds(120))
        }
        guard case .changed(let changed, let said) = outcome else { return outcome }
        guard store.record(id) != nil else { throw NotesChange.Failure.gone }
        let saved = changed.keepingReminders(from: store.notes(id) ?? notes)
        try store.saveNotes(saved, of: id)
        ActivityLog.record("meeting notes changed", [:])
        onNotesChange()
        return .changed(saved, said: said)
    }

    func delete(_ id: String) {
        guard recorder.meeting?.id != id, writingID != id else { return }
        store.delete(id)
        if case .ready(let done) = model.meetingNotes, done.id == id { dismissPreview() }
        ActivityLog.record("meeting deleted", [:])
        onNotesChange()
    }

    func remind(_ id: String, action actionID: String) async throws {
        guard !reminding.contains(actionID), let notes = store.notes(id),
              let index = notes.actions.firstIndex(where: { $0.id == actionID }), notes.actions[index].reminderID == nil else { return }
        reminding.insert(actionID)
        defer { reminding.remove(actionID) }
        let action = notes.actions[index]
        let item = try await AppleReminders.add(action.text, at: action.reminderDate(),
                                                notes: "From \(notes.title), a meeting Case took notes in.")
        guard var latest = store.notes(id), let at = latest.actions.firstIndex(where: { $0.id == actionID }) else { return }
        latest.actions[at].reminderID = item.id
        try store.saveNotes(latest, of: id)
        ActivityLog.record("meeting action reminded", [:])
        onNotesChange()
    }

    // MARK: The Meetings page

    func rows(calendar: Calendar = .current) -> [MeetingRow] {
        store.all().map { row($0, calendar: calendar) }
    }

    private func row(_ record: MeetingRecord, calendar: Calendar) -> MeetingRow {
        let notes = store.notes(record.id)
        let state: MeetingRow.State = if record.id == recorder.meeting?.id || record.ended == nil {
            .recording
        } else if notes != nil {
            .done
        } else if record.notesFailed == true {
            .failed
        } else {
            .writing
        }
        let transcript = Transcript.readable(store.lines(record.id), of: record, notes: notes).enumerated().map { index, line in
            MeetingRow.Line(line.who, Transcript.clock(line.start), line.text, isYou: line.side == .you, id: index)
        }
        let actions = (notes?.actions ?? []).map { action in
            MeetingRow.Action(action.text, id: action.id, owner: action.isSomeoneElses ? action.owner : nil, when: action.when,
                              isReminded: action.reminderID != nil)
        }
        return MeetingRow(
            id: record.id, title: notes?.title ?? Self.untitled(record), app: record.app, start: record.started,
            time: record.started.formatted(Date.FormatStyle(calendar: calendar).hour().minute()),
            duration: MeetingRow.minutes(from: record.started, to: record.ended ?? .now),
            people: Array(Set((notes?.speakers ?? [:]).values)).sorted(), state: state, summary: notes?.summary,
            sections: (notes?.sections ?? []).enumerated().map { MeetingRow.Section($1.heading, $1.points, id: $0) },
            actions: actions, transcript: transcript)
    }

    static func untitled(_ record: MeetingRecord) -> String {
        let kind = Recording.call(record.app ?? Recording.room)
        return kind.prefix(1).uppercased() + kind.dropFirst()
    }

    func asideBegan() { recorder.asideBegan() }
    func asideEnded() { recorder.asideEnded() }

    // MARK: Sleep

    private func sleeping() {
        guard let recording = model.recording, !recording.isPaused else { return }
        pausedForSleep = true
        pause()
    }

    private func woke() {
        guard pausedForSleep else { return }
        resume()
    }

    private func after(_ previous: Task<Void, Never>?, _ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        Task { @MainActor in
            await previous?.value
            await work()
        }
    }
}
