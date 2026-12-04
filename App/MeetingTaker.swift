import AppKit
import Brain
import CaseCore
import Hands
import Meetings
import NotchUI
import os

/// Takes notes in meetings. Once a call app has held the mic and played sound a few seconds, the notch asks whether to
/// take notes; Take notes starts recording, and Not now, or no answer in a minute, leaves that call alone until it's
/// over. Recording stops a minute after the call goes quiet. A meeting in a room is started and stopped by the user.
/// While one records, the notch shows amber bars and the time, with Pause and Stop a point away. Once it's over,
/// the voices are told apart, Claude writes the notes, the notch shows a preview, and the sound is deleted.
@MainActor
final class MeetingTaker {
    private static let log = Logger(subsystem: "com.manav.case", category: "meetings")
    /// How often the call apps are looked at.
    private static let lookEvery = Duration.seconds(2)
    /// How long the offer waits for an answer before it goes, taking no notes.
    static let offerWaits = Duration.seconds(60)

    /// How long "Writing notes…" holds the notch before it steps aside.
    static let writingShows = Duration.seconds(90)
    /// How long the notes preview stays in the notch.
    static let previewStays = Duration.seconds(30)

    private let model: NotchModel
    private let recorder = MeetingRecorder()
    let store = MeetingStore()
    private let voices = Speakers()
    /// Writes a meeting's notes: a stronger model than Case's quick jobs, with time for a long meeting.
    private let ask: NotesWriter.Ask = { try await ClaudeCLI.complete($0, instructions: $1, model: "sonnet", timeout: .seconds(300)) }
    /// Notes being written, one meeting after another, apart from recording so a new call never waits for them.
    private var writing: Task<Void, Never>?
    /// The meeting whose notes are being written now.
    private(set) var writingID: String?
    private var previewTimeout: Task<Void, Never>?
    /// Action items being added to Reminders right now.
    private var reminding: Set<String> = []
    private var watch = CallWatch()
    private var looking: Task<Void, Never>?
    /// Recording, pausing, resuming and stopping, one after another.
    private var changing: Task<Void, Never>?
    /// The speakers the call's sound is taken from, to follow when they change.
    private var outputDevice: String?
    private var warnedBlocked = false
    /// The call's sound was started over once because it was silent from the start.
    private var retriedSilence = false
    private var pausedForSleep = false
    /// The call the notch is offering to take notes for.
    private var offered: CallApps.Seen?
    private var offerTimeout: Task<Void, Never>?
    /// Moves the bars with the meeting's sound while one records.
    private var levels: Task<Void, Never>?
    /// Something worth a word in the notch, like the call's sound being blocked. False when the notch is busy with
    /// something else and it wasn't shown.
    var onHint: (String) -> Bool = { _ in false }
    /// A meeting started or ended, for the menu.
    var onChange: () -> Void = {}
    /// A meeting's notes changed: started, written, failed, deleted. For the Meetings page.
    var onNotesChange: () -> Void = {}

    init(model: NotchModel) {
        self.model = model
    }

    func start() {
        // A meeting cut off last time is closed where it stopped, and its notes written like any other's.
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
        // Chrome on another desktop, or in full screen, shows Accessibility no windows; its tabs' addresses still say
        // where the call is.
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
        // The tap follows the speakers it was made for, and only the helpers it was told about.
        let output = AudioProcesses.defaultOutputUID()
        if let call = watch.call, recorder.meeting?.kind == .call, output != outputDevice || call.sources != currentSources {
            outputDevice = output
            currentSources = call.sources
            changing = after(changing) { [recorder] in await recorder.restartCallSound(sources: call.sources) }
        }
        // On the very first call, macOS asks about System Audio Recording only as the call's sound is first taken,
        // and that take stays silent even once it's allowed. Starting it over once picks the sound up.
        if let silent = recorder.callSoundSilentFor, silent > 10, !retriedSilence {
            retriedSilence = true
            Self.log.info("The call's sound was silent from the start; starting it over")
            changing = after(changing) { [recorder] in await recorder.restartCallSound() }
        }
        if recorder.callSoundSeemsBlocked, !warnedBlocked {
            // Said once, when the notch is free to say it.
            warnedBlocked = onHint("Case hasn't heard the other side yet. If people are talking, allow Case in System Settings → Privacy & Security → Screen & System Audio Recording.")
        }
    }

    private var currentSources: [String] = []
    private var chromeTabs: (at: ContinuousClock.Instant, addresses: [String])?

    /// The addresses of Chrome's tabs, asked of Chrome at most every 10 seconds.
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

    /// Take notes, from the notch or the menu.
    func takeOffer() {
        guard let call = offered else { return }
        withdrawOffer()
        begin(.call, name: call.name, sources: watch.call?.sources ?? call.sources)
    }

    /// Not now, or no answer: this call is left alone until it's over, and the next one is asked about again.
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

    /// From the menu or the Meetings page: notes for a meeting with no call app, heard through the mic. A call
    /// being offered meanwhile is declined, so its ending later can't stop this one.
    func takeNotes() {
        // The notch shows a meeting the moment one's asked for, before the recorder has started it.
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
        // A preview of the last meeting's notes makes way for this one.
        if case .ready = model.meetingNotes { dismissPreview() }
        levels?.cancel()
        levels = Task { [weak self] in
            while !Task.isCancelled, let self, model.recording != nil {
                // Rises at once, falls back gently, like the bars while you hold ⌥⌘.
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
                // The one already going is the one shown; this start never was.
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

    /// Stop, from the notch or the menu. A call stopped this way isn't started again until it's over.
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
            ActivityLog.record("meeting ended", ["minutes": .number(Double(record.minutes())),
                                                 "lines": .number(Double(store.lines(record.id).count))])
            self?.writeNotes(record, inNotch: true)
        }
    }

    // MARK: Notes

    /// Tells the voices apart, has Claude write the notes, keeps them, and shows a preview. A meeting where nothing
    /// was said is dropped; one Claude can't write is kept with its transcript, to try again from the Meetings page.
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
            // A slow Claude doesn't hold the notch: the card steps aside, and the preview still comes when they're done.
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

    /// Gives each line of the other side, or of the room, the voice that said it, then deletes the sound: only the
    /// text is kept. If the voices can't be told apart, the lines stay as they were.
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

    /// The preview goes, from Open notes or by itself.
    func dismissPreview() {
        previewTimeout?.cancel()
        previewTimeout = nil
        if case .ready = model.meetingNotes { model.meetingNotes = nil }
    }

    /// Try again, from the Meetings page, after Claude couldn't write them.
    func retryNotes(_ id: String) {
        guard var record = store.record(id), record.notesFailed == true, writingID != id else { return }
        record.notesFailed = nil
        try? store.save(record)
        writeNotes(record, inNotch: false)
    }

    /// Fixes a meeting's notes as the user says, from its page, or answers what they asked about it. The notes are
    /// read again before saving, so a reminder set meanwhile isn't lost.
    func change(_ id: String, as request: String) async throws -> NotesChange.Outcome {
        guard let record = store.record(id), let notes = store.notes(id) else { throw NotesChange.Failure.gone }
        let transcript = Transcript.readable(store.lines(id), of: record, notes: notes)
        let outcome = try await NotesChange.apply(request, to: notes, of: record, transcript: transcript) {
            try await ClaudeCLI.complete($0, instructions: $1, model: "sonnet", timeout: .seconds(120))
        }
        guard case .changed(let changed, let said) = outcome else { return outcome }
        // Deleted while Claude was asked: saving would leave its notes behind on their own.
        guard store.record(id) != nil else { throw NotesChange.Failure.gone }
        let saved = changed.keepingReminders(from: store.notes(id) ?? notes)
        try store.saveNotes(saved, of: id)
        ActivityLog.record("meeting notes changed", [:])
        onNotesChange()
        return .changed(saved, said: said)
    }

    /// Deletes a meeting, notes, transcript and all. Not the one recording or being written.
    func delete(_ id: String) {
        guard recorder.meeting?.id != id, writingID != id else { return }
        store.delete(id)
        if case .ready(let done) = model.meetingNotes, done.id == id { dismissPreview() }
        ActivityLog.record("meeting deleted", [:])
        onNotesChange()
    }

    /// Adds an action item to Reminders, and keeps its reminder with the notes so the button stays set. A second
    /// tap while the first is still adding it does nothing.
    func remind(_ id: String, action actionID: String) async throws {
        guard !reminding.contains(actionID), let notes = store.notes(id),
              let index = notes.actions.firstIndex(where: { $0.id == actionID }), notes.actions[index].reminderID == nil else { return }
        reminding.insert(actionID)
        defer { reminding.remove(actionID) }
        let action = notes.actions[index]
        let item = try await AppleReminders.add(action.text, at: action.reminderDate(),
                                                notes: "From \(notes.title), a meeting Case took notes in.")
        // Read again: the notes may have changed while Reminders was asked.
        guard var latest = store.notes(id), let at = latest.actions.firstIndex(where: { $0.id == actionID }) else { return }
        latest.actions[at].reminderID = item.id
        try store.saveNotes(latest, of: id)
        ActivityLog.record("meeting action reminded", [:])
        onNotesChange()
    }

    // MARK: The Meetings page

    /// Every meeting as the Meetings page shows it, newest first: the one recording, ones being written, and the
    /// rest with their notes and transcripts.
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
            // The people the meeting named, not the user.
            people: Array(Set((notes?.speakers ?? [:]).values)).sorted(), state: state, summary: notes?.summary,
            sections: (notes?.sections ?? []).enumerated().map { MeetingRow.Section($1.heading, $1.points, id: $0) },
            actions: actions, transcript: transcript)
    }

    /// A meeting's name before its notes give it one: "Zoom call", "Google Meet", "Meeting".
    static func untitled(_ record: MeetingRecord) -> String {
        let kind = Recording.call(record.app ?? Recording.room)
        return kind.prefix(1).uppercased() + kind.dropFirst()
    }

    /// The user asked Case something with ⌥⌘: that's not part of the meeting.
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

    /// Runs `work` once `previous` is done, so changes happen in the order asked.
    private func after(_ previous: Task<Void, Never>?, _ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
        Task { @MainActor in
            await previous?.value
            await work()
        }
    }
}
