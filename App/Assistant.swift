import AppKit
import Brain
import Capture
import CaseCore
import Embeddings
import Hands
import Input
import Meetings
import Notes
import NotchUI
import Observation
import os
import Reminders
import Safety
import Setup
import Tools

/// Connects the hotkey, voice, notch and Claude.
final class Assistant {
    private static let hideAfter = Duration.seconds(30)
    private static let forgetAfter = Duration.seconds(20 * 60)
    nonisolated private static let log = Logger(subsystem: "com.manav.case", category: "assistant")

    private let model = NotchModel()
    /// What the menu bar menu shows.
    let menu = MenuState()
    /// What Case's window shows besides the chat it shares with the notch.
    let window = WindowModel()
    var notchModel: NotchModel { model }
    /// The chat being had, which every question and answer in the activity log is kept under.
    private var chatID = UUID().uuidString
    /// A past chat opened from the window: a fresh Claude doesn't remember it, so the next question carries it.
    private var continuing: ChatLog.Chat?
    /// What's said about the user changed in the window; Claude gets it with the next chat.
    private var aboutYouChanged = false
    /// Lights a meeting's changed notes down a few seconds after a change.
    private var changeFades: Task<Void, Never>?
    private var toolConfig: String?
    private var restarting: Task<Void, Never>?
    private var ideasTask: Task<Void, Never>?
    /// Notes for meetings: calls start it by themselves, a meeting in a room from the menu.
    private lazy var meetings = MeetingTaker(model: model)
    /// Downloads itself on first launch; until then notes are searched by their words alone.
    private let embedder = QwenEmbedder()
    private lazy var notes = try? NotesStore(embedder: embedder)
    /// Where noted files went after the user moved or renamed them.
    private let places = FilePlaces()
    private let reminders = ReminderBook(hasReplied: Messages.hasReplied, downloads: Assistant.downloads)
    /// Reminder cards that are due, waiting behind the one showing.
    private var reminderCards: [ReminderCard] = []
    private let confirmations = Confirmations()
    private let keyboard = Keyboard()
    private let speech = SpeechInput()
    private lazy var panel = NotchPanel(model: model, confirmations: confirmations)
    /// Shows where Case acts while it uses an app.
    private let cursor = CursorPanel()
    private var agent: ClaudeAgent?
    private var toolServer: ToolServer?
    private var answering: Task<Void, Never>?
    private let autoHide = AutoHide(after: hideAfter)
    /// What to go back to when typing or listening ends without a question.
    private var modeBeforeInput = NotchModel.Mode.resting
    private var lastActive = ContinuousClock.now
    private let setup = SetupFlow(system: .live())
    /// Case getting to know the user, once, right after setup.
    private lazy var onboarding = Onboarding(model: model, memory: SetupMemory(defaults: .standard), mac: Self.thisMac,
                                             keep: { [setup] in setup.keep($0) }, connect: Self.onboardingClaude)
    private var capturer: Capturer?
    private var downloadsWatch: FolderWatch?
    private lazy var fileNotices = FileNotices(model: model) { [unowned self] in
        model.mode == .resting && model.reminder == nil && model.meetingNotes == nil && confirmations.current == nil
    } isPointedAt: { [unowned self] in
        panel.frame.contains(NSEvent.mouseLocation)
    }

    func start() async {
        placePanel()
        model.onSubmit = { [weak self] in self?.ask($0) }
        model.onClose = { [weak self] in self?.forget(because: "closed") }
        startWindow()
        model.lookUpFile = Self.lookUpFile
        model.onOpenFile = Self.openFile
        model.onReminderDone = { [weak self] id in self?.finishReminder(id, snooze: false) }
        model.onReminderSnooze = { [weak self] id in self?.finishReminder(id, snooze: true) }
        keyboard.onHotkey = { [weak self] in self?.hotkey($0) }
        keyboard.onEscape = { [weak self] in self?.escape() ?? false }
        keyboard.onReturn = { [weak self] in self?.confirmWithReturn() ?? false }
        claimEscapeWhileNeeded()
        speech.onText = { [weak self] in self?.model.heard = $0 }
        speech.onLevel = { [weak self] in self?.model.level = $0 }
        setup.show = { [weak self] in self?.showSetup($0) }
        model.onSetup = { [weak self] in self?.setupButton($0) }
        model.onRetry = { [weak self] in self?.onboarding.retry() }
        onboarding.onAsked = { [weak self] in self?.onboardingAsked(first: $0) }

        Task { await prepareSpeech() }
        Task { await followCursor() }
        setup.start()
        await setup.waitForAccessibility()
        keyboard.start()
        // Reminders don't need Claude, so they run even while it's being set up.
        await startReminders()
        await setup.waitUntilReady()
        startMeetings()
        menu.phase = .starting
        refreshClaude(checkingCLI: false)
        await onboard()
        await startAgent()
        menu.phase = .ready
        refreshClaude(checkingCLI: false)
        if let held = setup.takeHeldQuestion() { ask(held) }
        startEndOfDay()
        startMeaningSearch()
        // After setup, so Full Disk Access is on and the Mac never asks for Downloads on its own.
        await startCapture()
    }

    func placePanel() {
        if let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main {
            panel.show(on: screen)
        }
    }

    // MARK: Menu

    /// One line on what Case is doing, at the top of the menu.
    var status: String {
        if model.isOnboarding { return "Getting to know you" }
        switch menu.phase {
        case .starting: return "Case is starting…"
        case .settingUp: return "Finishing setup"
        case .ready: return model.exchanges.last?.status == .working ? "Case is answering…" : "Case is ready"
        }
    }

    /// Ask Case from the menu: the typing box opens, as a tap of ⌥⌘ does.
    func askFromMenu() {
        if model.mode != .typing { startTyping() }
    }

    /// Pauses or resumes reading new files in Downloads. What lands while paused is never read.
    func watchDownloads(_ on: Bool) {
        guard let capturer else { return }
        menu.watchesDownloads = on
        ActivityLog.record(on ? "downloads resumed" : "downloads paused", [:])
        Task {
            if on {
                await capturer.resume()
                await capturer.scan()
            } else {
                await capturer.pause()
            }
        }
    }

    func showSample(_ mode: NotchModel.Mode) {
        model.mode = mode
    }

    /// The meeting dot and time beside the notch, on and off, to see it without a call.
    func toggleSampleRecording() {
        model.recording = model.recording == nil ? .sample : nil
    }

    /// The offer beside the notch, on and off, to see it without a call.
    func toggleSampleOffer() {
        model.offer = model.offer == nil ? MeetingOffer(app: "Google Meet") : nil
    }

    // MARK: Meetings

    private func startMeetings() {
        meetings.onHint = { [weak self] text in
            guard let self, model.mode == .resting || model.mode.isHint else { return false }
            showHint(text)
            return true
        }
        meetings.onChange = { [weak self] in
            guard let self else { return }
            menu.isTakingMeetingNotes = model.recording != nil
            refreshMeetings()
        }
        meetings.onNotesChange = { [weak self] in self?.refreshMeetings() }
        model.onOpenMeetingNotes = { [weak self] id in self?.openMeeting(id) }
        window.onTakeNotes = { [weak self] in self?.meetings.takeNotes() }
        window.onRetryMeetingNotes = { [weak self] id in self?.meetings.retryNotes(id) }
        window.onDeleteMeeting = { [weak self] id in self?.meetings.delete(id) }
        window.onRemindAction = { [weak self] meeting, action in self?.remind(action, of: meeting) }
        window.onChangeMeeting = { [weak self] meeting, request in self?.change(meeting, as: request) }
        meetings.start()
        refreshMeetings()
        #if DEBUG
        // For testing calls from the terminal without clicking the notch:
        // `notifyutil`-style posts of "com.manav.case.debug.meeting" with take, decline, stop, room (notes for a
        // meeting in a room), open (the newest meeting's notes), transcript, or fix:<words> for the open meeting's box.
        DistributedNotificationCenter.default().addObserver(forName: .init("com.manav.case.debug.meeting"), object: nil, queue: .main) { [weak self] note in
            let command = note.object as? String
            MainActor.assumeIsolated {
                switch command {
                case "take": self?.meetings.takeOffer()
                case "decline": self?.model.onOfferDismiss()
                case "stop": self?.meetings.stopByUser()
                case "room": self?.meetings.takeNotes()
                case "open": if let id = self?.meetings.store.all().first?.id { self?.openMeeting(id) }
                case "transcript": self?.window.showsTranscript.toggle()
                // "fix:<words>": typed into the open meeting's box.
                case let command? where command.hasPrefix("fix:"):
                    guard let self, let meeting = self.window.meetings.first(where: { $0.id == self.window.openMeeting }) else { return }
                    self.change(meeting, as: String(command.dropFirst(4)))
                default: break
                }
            }
        }
        #endif
    }

    /// The Meetings page, from what's kept: the one recording at the top, then the rest, newest first.
    private func refreshMeetings() {
        window.meetings = meetings.rows()
        if let open = window.openMeeting, !window.meetings.contains(where: { $0.id == open }) { window.openMeeting = nil }
    }

    /// Open notes, from the notch: the meeting on the Meetings page.
    private func openMeeting(_ id: String) {
        meetings.dismissPreview()
        refreshMeetings()
        window.page = .meetings
        window.openMeeting = id
        window.showsTranscript = false
        Self.log.info("Opening a meeting's notes; the window can\(self.openWindow == nil ? "'t" : "", privacy: .public) be opened")
        openWindow?()
    }

    private func remind(_ action: MeetingRow.Action, of meeting: MeetingRow) {
        Task {
            do {
                try await meetings.remind(meeting.id, action: action.id)
            } catch {
                Self.log.error("Couldn't add a meeting's action to Reminders: \(error.localizedDescription, privacy: .public)")
                showHint("Couldn't add that to Reminders: \(error.localizedDescription)")
            }
        }
    }

    /// Typed on a meeting's page: its notes changed there, or the question answered there. The page stays. One
    /// at a time; what changed is lit for a few seconds, then fades.
    private func change(_ meeting: MeetingRow, as request: String) {
        guard window.meetingChange != .working else { return }
        changeFades?.cancel()
        window.meetingChangeID = meeting.id
        window.meetingChange = .working
        window.meetingUpdated = []
        Task {
            do {
                switch try await meetings.change(meeting.id, as: request) {
                case .changed(_, let said):
                    // The rows were refreshed as the notes were saved.
                    let after = window.meetings.first { $0.id == meeting.id }
                    window.meetingUpdated = after?.newlyWritten(since: meeting) ?? []
                    window.meetingChange = .changed(said)
                    Self.log.info("Changed a meeting's notes, \(self.window.meetingUpdated.count) parts lit")
                    window.meetingDraft = ""
                    changeFades = Task {
                        try? await Task.sleep(for: .seconds(6))
                        guard !Task.isCancelled else { return }
                        window.meetingUpdated = []
                        window.meetingChange = .idle
                        Self.log.info("A meeting's changed notes are lit no more")
                    }
                case .answered(let answer):
                    window.meetingChange = .answered(answer)
                    Self.log.info("Answered about a meeting, its notes unchanged")
                    window.meetingDraft = ""
                }
            } catch {
                window.meetingChange = .failed(error.localizedDescription)
                Self.log.error("Couldn't change a meeting's notes: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// The menu's Take Meeting Notes, for a meeting with no call app; or Stop, while one is recording.
    func meetingNotes() {
        if model.recording != nil {
            meetings.stopByUser()
        } else if meetings.isOffering {
            meetings.takeOffer()
        } else {
            meetings.takeNotes()
        }
    }

    func showSampleReminder() {
        model.reminder = .sample
    }

    func confirm(_ confirmation: Confirmation) async -> Bool {
        let hadKeyboard = panel.isKeyWindow
        panel.takeKeyboard()
        defer { if !hadKeyboard, confirmations.current == nil, model.mode != .typing { panel.releaseKeyboard() } }
        return await confirmations.ask(confirmation)
    }

    // MARK: Window

    private func startWindow() {
        window.name = NSFullUserName().split(separator: " ").first.map(String.init) ?? ""
        window.onAsk = { [weak self] in self?.ask($0, source: "window, typed", inNotch: false) }
        window.onStop = { [weak self] in
            Control.stop()
            Task { await self?.agent?.interrupt() }
        }
        window.onNewChat = { [weak self] in self?.newChatFromWindow() }
        window.onOpenChat = { [weak self] in self?.open($0) }
        window.onDeleteChat = { [weak self] in self?.delete($0) }
        window.onChangeAboutYou = { [weak self] in self?.changeAboutYou($0) }
        window.onShow = { [weak self] page in self?.refreshWindow(page) }
        window.onCompleteReminder = { [weak self] in self?.completeReminder($0) }
        window.onDeleteSmartReminder = { [weak self] in self?.deleteSmartReminder($0) }
        refreshChats()
    }

    /// Reads what the page shows, fresh each time it's shown or the window comes to the front.
    func refreshWindow(_ page: WindowModel.Page? = nil) {
        refreshChats()
        refreshReminders()
        refreshClaude()
        switch page ?? window.page {
        case .chat: refreshIdeas()
        case .notes: refreshNotes()
        case .meetings: refreshMeetings()
        case .reminders: break
        case .aboutYou: window.aboutYou = AboutYou().lines
        }
    }

    /// Brings the window to the front, set by the menu bar's mark, which can open it.
    var openWindow: (() -> Void)?

    /// Opens the window on a page, from the menu.
    func show(_ page: WindowModel.Page) {
        window.page = page
        if page == .notes { window.openNoteDay = nil }
        refreshWindow(page)
    }

    /// The menu's Today's Notes: today's page, opened. With nothing saved today, the list.
    func showTodaysNotes() {
        show(.notes)
        window.openNoteDay = Day(.now, in: .current).description
    }

    private func refreshChats() {
        Task.detached { [window] in
            ActivityLog.flush()
            let chats = ChatLog.load()
            await MainActor.run { window.chats = chats }
        }
    }

    private func newChatFromWindow() {
        guard !model.isOnboarding else { return }
        if model.exchanges.last?.status == .working {
            Control.stop()
            Task { await agent?.interrupt() }
        }
        endChat(because: "new chat")
        if model.mode == .conversation { model.mode = .resting }
    }

    /// A past chat from Recent: shown as it was, and continued if the user asks more in it.
    private func open(_ chat: ChatLog.Chat) {
        guard !model.isOnboarding, chat.id != chatID || model.exchanges.isEmpty else { return }
        if model.exchanges.last?.status == .working {
            Control.stop()
            Task { await agent?.interrupt() }
        }
        endChat(because: "opened another chat")
        chatID = chat.id
        continuing = chat
        model.exchanges = chat.turns.map(Exchange.init)
        window.currentChatID = chat.id
        lastActive = .now
    }

    private func delete(_ chat: ChatLog.Chat) {
        if chat.id == chatID, !model.exchanges.isEmpty {
            if model.exchanges.last?.status == .working {
                Control.stop()
                Task { await agent?.interrupt() }
            }
            endChat(because: nil)
            if model.mode == .conversation { model.mode = .resting }
        }
        window.chats.removeAll { $0.id == chat.id }
        Task.detached { [weak self] in
            ActivityLog.flush()
            do {
                try ChatLog.delete(chat)
            } catch {
                Self.log.error("Couldn't delete a chat: \(error.localizedDescription, privacy: .public)")
            }
            await self?.refreshChats()
        }
    }

    /// The last 90 days of notes, newest day first.
    private func refreshNotes() {
        guard let notes else { return }
        let calendar = Calendar.current
        let today = Day(.now, in: calendar)
        Task {
            let days = (try? await notes.days(from: today.adding(-90, in: calendar), to: today)) ?? []
            window.notes = days.reversed().map { Self.noteDay($0, today: today, calendar: calendar) }
        }
    }

    /// The questions under a fresh chat's box. The ones kept from last time show when the notes haven't changed;
    /// otherwise ones built from the records show at once, and Claude writes new ones.
    private func refreshIdeas() {
        guard let notes, ideasTask == nil else { return }
        let calendar = Calendar.current
        let today = Day(.now, in: calendar)
        ideasTask = Task {
            defer { ideasTask = nil }
            let entries = ((try? await notes.days(from: today.adding(-90, in: calendar), to: today)) ?? []).flatMap(\.entries)
            guard let input = NoteQuestions.input(entries, today: today, calendar: calendar) else {
                window.ideas = NoteQuestions.starters
                return
            }
            if let kept = NoteQuestions.Kept.load(), kept.isFor(input) {
                window.ideas = kept.questions
                return
            }
            let built = NoteQuestions.fallback(entries, today: today, calendar: calendar)
            if window.ideas.isEmpty { window.ideas = built }
            guard let written = await NoteQuestions.ask(input, using: { try await ClaudeCLI.complete($0, instructions: $1) }) else {
                window.ideas = built
                return
            }
            let questions = NoteQuestions.toppedUp(written, with: built)
            NoteQuestions.Kept(for: input, questions: questions).save()
            window.ideas = questions
        }
    }

    private static func noteDay(_ day: DayNotes, today: Day, calendar: Calendar) -> NoteDay {
        let rows = day.entries.sorted { $0.at > $1.at }.map { entry in
            NoteRow(id: entry.id, time: FriendlyDate.time(entry.at, calendar: calendar), text: entry.text, tag: entry.tag,
                    amount: entry.amountText, from: entry.origin)
        }
        return NoteDay(id: day.day.description, title: day.title(today: today, calendar: calendar), date: day.date(calendar: calendar),
                       summary: day.summary, notes: rows, start: day.day.start(in: calendar))
    }

    /// The user told Case what to change about them: Claude rewrites the list, and the lines it changed light up.
    private func changeAboutYou(_ request: String) {
        guard window.aboutYouState != .working else { return }
        let before = AboutYou().lines
        window.aboutYouState = .working
        window.aboutYouUpdated = []
        Task {
            do {
                let after = try await AboutYouChange.apply(Redaction.hidingSecrets(in: request).text, to: before)
                guard after != before else {
                    window.aboutYouState = .unchanged
                    return
                }
                AboutYou().save(lines: after)
                let saved = AboutYou().lines
                window.aboutYou = saved
                window.aboutYouDraft = ""
                window.aboutYouUpdated = AboutYouChange.newLines(saved, comparedWith: before)
                window.aboutYouState = .updated
                ActivityLog.record("about you changed", [
                    "request": .string(Redaction.hidingAll(in: request)),
                    "before": .array(before.map(JSON.string)), "after": .array(saved.map(JSON.string)),
                ])
                aboutYouChanged = true
                // With no chat going, Claude can start over knowing it now.
                if model.exchanges.isEmpty { restartClaude() }
                // The glow fades after a while; the list stays.
                try? await Task.sleep(for: .seconds(8))
                if window.aboutYou == saved {
                    window.aboutYouUpdated = []
                    if window.aboutYouState == .updated { window.aboutYouState = .idle }
                }
            } catch {
                window.aboutYouState = .failed(error.localizedDescription)
                Self.log.error("Couldn't change About you: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Both kinds of reminder: the smart ones Case keeps, and the Reminders app's not done yet.
    private func refreshReminders() {
        Task {
            let items = (try? await AppleReminders.upcoming()) ?? []
            window.reminders = items.map { item in
                ReminderRow(id: item.id, title: item.title, due: item.due.map { FriendlyDate.day($0) },
                            isLate: item.due.map { $0 < .now } ?? false, isRepeating: item.isRepeating)
            }
            window.smartReminders = await reminders.reminders.map { reminder in
                let kind: SmartRow.Kind = switch reminder.kind {
                case .app: .app
                case .file: .file
                case .reply: .reply
                }
                return SmartRow(id: reminder.id, text: reminder.text, kind: kind, when: reminder.when(), state: reminder.stateText())
            }
        }
    }

    private func completeReminder(_ row: ReminderRow) {
        window.reminders.removeAll { $0.id == row.id }
        Task {
            do {
                _ = try await AppleReminders.complete(row.id)
                ActivityLog.record("reminder done", ["title": .string(row.title), "from": "window"])
            } catch {
                Self.log.error("Couldn't complete a reminder: \(error.localizedDescription, privacy: .public)")
            }
            refreshReminders()
        }
    }

    private func deleteSmartReminder(_ row: SmartRow) {
        window.smartReminders.removeAll { $0.id == row.id }
        Task {
            _ = await reminders.remove(row.id)
            ActivityLog.record("smart reminder deleted", ["text": .string(row.text), "from": "window"])
            refreshReminders()
        }
    }

    /// What the sidebar's last line says about Claude Code: signed out or missing first, else how Case is.
    private func refreshClaude(checkingCLI: Bool = true) {
        let phase: ClaudeStatus.State = switch menu.phase {
        case .starting: .starting
        case .settingUp: .settingUp
        case .ready: .ready
        }
        let problem = window.claude.state == .signedOut || window.claude.state == .notInstalled
        if !problem || checkingCLI == false { window.claude.state = phase }
        guard checkingCLI else { return }
        Task {
            switch await ClaudeCLI.status() {
            case .ready: window.claude.state = phase
            case .signedOut: window.claude.state = .signedOut
            case .notInstalled: window.claude.state = .notInstalled
            }
            if window.claude.version == nil { window.claude.version = await ClaudeCLI.version() }
        }
    }

    // MARK: Setup

    /// An answer failed: if Claude Code was removed or signed out meanwhile, walk through setup again.
    private func checkClaude() async {
        guard await ClaudeCLI.status() != .ready else { return }
        forget(because: "claude unavailable")
        setup.recheck()
        await setup.waitUntilReady()
        menu.phase = .ready
        refreshClaude(checkingCLI: false)
        if let held = setup.takeHeldQuestion() { ask(held) }
    }

    /// Setup shows once the notch is free; while the user types or talks, it waits behind them.
    private func showSetup(_ setup: Setup?) {
        if model.mode == .typing || model.mode == .listening {
            modeBeforeInput = SetupFlow.mode(showing: setup, over: modeBeforeInput, isReady: self.setup.isReady)
            return
        }
        if setup != nil, !self.setup.isReady {
            menu.phase = .settingUp
            refreshClaude(checkingCLI: false)
        }
        let shown = SetupFlow.mode(showing: setup, over: model.mode, isReady: self.setup.isReady)
        if model.mode != shown { model.mode = shown }
    }

    private func setupButton(_ button: SetupButton) {
        // "Continue setup" under a held question goes back to the checklist; the question waits.
        if case .setup(.held) = model.mode {
            model.mode = .resting
            return setup.present()
        }
        setup.press(button)
    }

    private func prepareSpeech() async {
        do {
            try await speech.prepare()
        } catch {
            Self.log.error("Speech isn't ready: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func startAgent() async {
        let tools = Toolbox.tools(notes: notes, places: places, reminders: reminders, meetings: meetings.store) { [weak self] confirmation in await self?.confirm(confirmation) ?? false }
        let server = try? ToolServer(tools: tools)
        let config = try? await server?.start()
        toolServer = server
        toolConfig = config
        let agent = ClaudeAgent(.init(instructions: Self.instructions, toolServer: config))
        self.agent = agent
        try? await agent.start()
    }

    // MARK: Onboarding

    /// The first time Case is set up, it gets to know the user before anything else; "Case is ready" comes after.
    private func onboard() async {
        guard !onboarding.isDone else { return }
        setup.postponeReady()
        model.mode = .conversation
        await onboarding.run()
        if model.mode == .typing || model.mode == .listening { speech.cancel() }
        model.mode = .resting
        modeBeforeInput = .resting
        if confirmations.current == nil { panel.releaseKeyboard() }
        setup.announceReady()
    }

    /// A question from onboarding is showing: the box to type the answer opens, as it does after a typed question.
    private func onboardingAsked(first: Bool) {
        guard model.mode == .conversation else { return }
        if first || panel.isKeyWindow { startTyping() }
    }

    /// The name on the Mac's account and the apps in Applications, which onboarding checks with the user.
    private static var thisMac: Onboarding.Mac {
        let folders = ["/Applications", NSHomeDirectory() + "/Applications"]
        let apps = folders.flatMap { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }
        let names = Set(apps.filter { $0.hasSuffix(".app") }.map { String($0.dropLast(4)) }).sorted()
        return Onboarding.Mac(accountName: NSFullUserName(), apps: Array(names.prefix(200))) { await ClaudeCLI.status() }
    }

    /// Onboarding's own Claude: its own instructions, no built-in tools, and only onboarding's tools from Case.
    private static func onboardingClaude(_ tools: [Tool]) async throws -> Onboarding.Session {
        let server = try ToolServer(tools: tools)
        let config = try await server.start()
        let agent = ClaudeAgent(.init(instructions: Onboarding.instructions, builtInTools: [], toolServer: config))
        try? await agent.start()
        return Onboarding.Session(agent: agent) {
            await agent.shutDown()
            server.stop()
        }
    }

    // MARK: Hotkey

    private func hotkey(_ action: HotkeyGesture.Action) {
        switch action {
        case .tap: model.mode == .typing ? endInput() : startTyping()
        case .holdBegan: startListening()
        case .holdEnded: Task { await finishListening() }
        case .holdCancelled: cancelListening()
        }
    }

    private func beginInput(_ mode: NotchModel.Mode) {
        forgetIfQuiet()
        fileNotices.stepAside()
        modeBeforeInput = NotchModel.Mode.toComeBackTo(from: model.mode, before: modeBeforeInput)
        model.mode = mode
        // Bringing back a finished answer starts its quiet clock again, so it still tucks away if left alone.
        if !model.isOnboarding, let last = model.exchanges.last, last.status != .working { hideLater(last.id) }
    }

    private func endInput() {
        model.mode = modeBeforeInput
        if modeBeforeInput == .resting, confirmations.current == nil { panel.releaseKeyboard() }
    }

    private func startTyping() {
        beginInput(.typing)
        panel.takeKeyboard()
    }

    private func startListening() {
        model.heard = ""
        beginInput(.listening)
        // In a meeting, what's said to Case isn't part of it.
        meetings.asideBegan()
        speech.start()
    }

    private func finishListening() async {
        guard model.mode == .listening else { return }
        defer { meetings.asideEnded() }
        do {
            let heard = try await speech.stop()
            if confirmations.current != nil {
                confirmations.answer(spoken: heard)
                endInput()
            } else if heard.isEmpty {
                Self.log.info("Heard nothing")
                showHint("Didn't catch that. Hold ⌥⌘ while you speak.")
            } else {
                ask(heard, source: "notch, spoken")
            }
        } catch {
            Self.log.error("Listening failed: \(error.localizedDescription, privacy: .public)")
            showHint(error.localizedDescription)
        }
    }

    private func cancelListening() {
        guard model.mode == .listening else { return }
        speech.cancel()
        meetings.asideEnded()
        endInput()
    }

    // MARK: Keys

    private func escape() -> Bool {
        // Typing in the window, Esc is the window's.
        if window.isKey, confirmations.current == nil { return false }
        if confirmations.current != nil {
            confirmations.answer(false)
            return true
        }
        if model.isOnboarding { return escapeInOnboarding() }
        if fileNotices.escape() { return true }
        switch model.mode {
        case .listening: cancelListening()
        case .typing: model.exchanges.isEmpty ? endInput() : forget(because: "esc")
        case .conversation where model.exchanges.last?.status == .working:
            Control.stop()
            Task { await agent?.interrupt() }
        case .conversation, .hint: forget(because: "esc")
        case .notice: model.mode = .resting
        // Reminder cards only close from their buttons: Esc pressed in another app shouldn't dismiss one.
        case .resting, .setup: return false
        }
        return true
    }

    /// Onboarding can't be closed or stopped: Esc only puts away the typing box or a hint, or stops listening.
    private func escapeInOnboarding() -> Bool {
        switch model.mode {
        case .listening: cancelListening()
        case .typing: endInput()
        case .hint: model.mode = .conversation
        default: return false
        }
        return true
    }

    /// Esc is Case's only while the notch shows something Esc stops or closes: listening, an answer being written or
    /// shown, a yes-or-no question, a notice. Then the app in front doesn't get it too; the rest of the time it's theirs.
    private func claimEscapeWhileNeeded() {
        keyboard.claimsEscape = withObservationTracking {
            !window.isKey && (confirmations.current != nil || Self.escapeCloses(model.mode, onboarding: model.isOnboarding))
        } onChange: {
            Task { @MainActor [weak self] in self?.claimEscapeWhileNeeded() }
        }
    }

    /// The modes `escape()` acts on.
    private static func escapeCloses(_ mode: NotchModel.Mode, onboarding: Bool) -> Bool {
        if onboarding {
            return switch mode {
            case .listening, .typing, .hint: true
            default: false
            }
        }
        return switch mode {
        case .resting, .setup: false
        case .listening, .typing, .conversation, .hint, .notice: true
        }
    }

    private func confirmWithReturn() -> Bool {
        // Return typed anywhere else, like the window's box, is never a yes.
        guard panel.isKeyWindow, confirmations.current != nil, confirmations.acceptsReturn else { return false }
        confirmations.answer(true)
        return true
    }

    // MARK: Conversation

    private func ask(_ question: String, source: String = "notch, typed", inNotch: Bool = true) {
        // During onboarding, whatever the user types or says answers its question.
        if onboarding.isRunning {
            model.mode = .conversation
            return onboarding.answer(question)
        }
        // Before setup is done there's nothing to answer with: the question is kept, and answered once it is.
        guard setup.isReady else { return hold(question) }
        Task {
            // Something switched off since setup: the checklist comes back, and the question waits for it.
            guard await setup.isStillReady() else {
                hold(question)
                await setup.waitUntilReady()
                if let held = setup.takeHeldQuestion() { answer(held, source: source, inNotch: true) }
                return
            }
            answer(question, source: source, inNotch: inNotch)
        }
    }

    private func hold(_ question: String) {
        if model.mode == .typing || model.mode == .listening { panel.releaseKeyboard() }
        model.mode = .setup(setup.hold(question))
    }

    /// `inNotch` is false for a question asked in the window: the notch stays as it is.
    private func answer(_ question: String, source: String, inNotch: Bool) {
        guard agent != nil else { return showHint("Case is still starting. Try again in a moment.") }
        autoHide.cancel()
        confirmations.denyAll()
        forgetIfQuiet()
        lastActive = .now
        Control.resume()
        let exchange = Exchange(question: question)
        let turn = ActivityLog.Turn(chat: chatID, turn: exchange.id.uuidString)
        model.exchanges.append(exchange)
        if inNotch { model.mode = .conversation }
        window.currentChatID = chatID
        ActivityLog.record("asked", ["question": .string(Redaction.hidingAll(in: question)), "source": .string(source)], in: turn)
        ActivityLog.beginTurn(turn)
        var message = Self.stamped(question)
        if let earlier = continuing {
            continuing = nil
            if let context = ChatLog.context(of: earlier) { message = context + "\n\n" + message }
        }
        refreshChats()

        answering = Task {
            // Kept here, not read back from the chat on screen: a new chat can replace that mid-answer, and what
            // was answered is still saved.
            var answer = "", steps: [String] = []
            defer {
                if ActivityLog.currentTurn == turn { ActivityLog.endTurn() }
                refreshChats()
            }
            do {
                // A Claude being started over finishes first, so the question goes to the one that stays.
                await restarting?.value
                guard let agent = self.agent else { throw AgentError.cancelled }
                for try await event in agent.send(message) {
                    switch event {
                    case .text(let piece):
                        answer += piece
                        update(exchange.id) {
                            $0.answer += piece
                            $0.step = nil
                        }
                    case .tool(let name, let input):
                        let label = Toolbox.label(for: name, input: input)
                        steps.append(label)
                        update(exchange.id) {
                            $0.steps.append(label)
                            $0.step = label
                        }
                    }
                }
                update(exchange.id) { $0.status = .done }
                record(turn, "answered", answer: answer, steps: steps)
                // Typed questions keep the keyboard, so the follow-up box is ready to type into.
                if panel.isKeyWindow, model.mode == .conversation { beginInput(.typing) }
                hideLater(exchange.id)
            } catch AgentError.cancelled {
                update(exchange.id) { $0.status = .stopped }
                record(turn, "stopped", answer: answer, steps: steps)
                hideLater(exchange.id)
            } catch {
                update(exchange.id) { $0.status = .failed(error.localizedDescription) }
                record(turn, "failed", answer: answer, steps: steps, error: error.localizedDescription)
                hideLater(exchange.id)
                await checkClaude()
            }
            // Apps Case brought forward to work in give way to the one the user was in.
            Control.hideCursor()
            await Control.switchBack()
            lastActive = .now
        }
    }

    /// Moves Case's cursor wherever Control acts, for as long as Case runs.
    private func followCursor() async {
        for await move in Control.cursorMoves() {
            switch move {
            case .to(let point): cursor.move(to: point, glide: Control.cursorGlide)
            case .away: cursor.hide()
            }
        }
    }

    /// Claude's instructions are set once at launch, so each question carries the date and time it's asked.
    private static func stamped(_ question: String) -> String {
        "[\(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide).year().hour().minute()))]\n\(question)"
    }

    // MARK: End of day

    /// Runs the 11 pm job at launch, at 11 pm, and on waking, so a day missed while the Mac slept is caught up.
    private func startEndOfDay() {
        guard let notes else { return }
        let instructions = Instructions.summary
        let run: @Sendable () async -> Void = { await notes.endOfDay { try await ClaudeCLI.complete($0, instructions: instructions) } }
        Task {
            while true {
                await run()
                try? await Task.sleep(for: .seconds(max(notes.nextEndOfDay(after: .now).timeIntervalSinceNow, 60)))
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { _ in
            Task { await run() }
        }
    }

    /// Gets the model onto the Mac in the background, then fingerprints every note that doesn't have one yet.
    /// A download that failed, like while offline, is tried again each time the Mac wakes.
    private func startMeaningSearch() {
        catchUpMeaningSearch()
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.catchUpMeaningSearch() }
        }
    }

    private func catchUpMeaningSearch() {
        Task { [embedder, notes] in
            if await !embedder.isDownloaded {
                let start = ContinuousClock.now
                let ready = await embedder.prepare()
                ActivityLog.record("meaning search", ["ready": .bool(ready), "seconds": .number((ContinuousClock.now - start) / .seconds(1))])
                guard ready else { return }
            }
            // Notes typed by hand, or summaries written while Case was closed, get theirs too.
            await notes?.embedMissing()
        }
    }

    // MARK: Files from Downloads

    /// Reads new files in Downloads as they land, and looks again on wake for any Claude couldn't be reached about.
    private func startCapture() async {
        guard let notes else { return }
        let capturer = Capturer(notes: notes, places: places) { instructions, input in
            try await ClaudeCLI.complete(input, instructions: instructions)
        }
        self.capturer = capturer
        menu.watchesDownloads = await !capturer.isPaused
        await fileNotices.start(capturer)
        downloadsWatch = FolderWatch(Paths.downloads) { Task { await capturer.scan() } }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: nil) { _ in
            Task { await capturer.scan() }
        }
        Task { await capturer.scan() }
    }

    // MARK: Reminders

    /// Checks every 15 seconds and on waking, and watches app switches. Cards left showing at the last quit come back.
    private func startReminders() async {
        show(await reminders.unfinished())
        Task {
            while true {
                await checkReminders()
                try? await Task.sleep(for: .seconds(15))
            }
        }
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { await self?.checkReminders() }
        }
        center.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard let bundleID = app?.bundleIdentifier, app != .current else { return }
            Task { await self?.appOpened(bundleID) }
        }
    }

    private func checkReminders() async {
        show(await reminders.check())
        // A reminder finished some other way, like Claude marking it done, takes its card with it.
        let live = Set(await reminders.reminders.map(\.id))
        reminderCards.removeAll { !live.contains($0.id) }
        if let card = model.reminder, !live.contains(card.id) { model.reminder = nil }
        showNextReminder()
    }

    private func appOpened(_ bundleID: String) async {
        show(await reminders.appOpened(bundleID))
    }

    private func show(_ alerts: [ReminderAlert]) {
        for alert in alerts where model.reminder?.id != alert.id && !reminderCards.contains(where: { $0.id == alert.id }) {
            reminderCards.append(ReminderCard(id: alert.id, title: alert.text, detail: alert.detail))
            ActivityLog.record("reminder", ["id": .string(alert.id)])
        }
        showNextReminder()
    }

    /// One card at a time; the next one shows when it's done or snoozed.
    private func showNextReminder() {
        guard model.reminder == nil, !reminderCards.isEmpty else { return }
        model.reminder = reminderCards.removeFirst()
    }

    private func finishReminder(_ id: String, snooze: Bool) {
        Task {
            if snooze { await reminders.snooze(id) } else { await reminders.remove(id) }
        }
        reminderCards.removeAll { $0.id == id }
        if model.reminder?.id == id { model.reminder = nil }
        showNextReminder()
    }

    /// Files in Downloads and when each arrived there.
    nonisolated private static func downloads() -> [ArrivedFile] {
        let keys: Set<URLResourceKey> = [.addedToDirectoryDateKey, .creationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: .downloadsDirectory, includingPropertiesForKeys: Array(keys))) ?? []
        return urls.compactMap { url in
            let values = try? url.resourceValues(forKeys: keys)
            return (values?.addedToDirectoryDate ?? values?.creationDate).map { ArrivedFile(name: url.lastPathComponent, created: $0) }
        }
    }

    // MARK: Files in answers

    /// A path Claude wrote in an answer, if it's a file Case may show: "~/…", "iCloud Drive/…" or a full path.
    private static func lookUpFile(_ path: String) -> FileLookup {
        guard ["~/", "/", "iCloud Drive/"].contains(where: path.hasPrefix) else { return .notAFile }
        let policy = FilePolicy.standard
        let url = policy.resolve(path)
        guard policy.check(url) == .allowed else { return .notAFile }
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing(url.lastPathComponent) }
        let folder = policy.shortPath(url.deletingLastPathComponent())
        let trail = folder.hasPrefix("~/") ? String(folder.dropFirst(2)) : folder == "~" ? "Home" : folder
        return .found(FileRef(url: url, folder: trail.split(separator: "/").joined(separator: " › ")))
    }

    /// The user clicked a file card. Files Case won't open (scripts, installers) are shown in Finder instead.
    private static func openFile(_ url: URL) {
        ActivityLog.record("clicked", ["path": .string(FilePolicy.standard.shortPath(url))])
        guard Files.openVerdict(for: url) == .open else {
            return NSWorkspace.shared.activateFileViewerSelecting([url])
        }
        Task { try? await Files.open(url) }
    }

    private func record(_ turn: ActivityLog.Turn, _ event: String, answer: String, steps: [String], error: String? = nil) {
        var details: [String: JSON] = ["answer": .string(Redaction.hidingAll(in: answer)), "steps": .array(steps.map(JSON.string))]
        if let error { details["error"] = .string(error) }
        ActivityLog.record(event, details, in: turn)
    }

    private func update(_ id: UUID, _ change: (inout Exchange) -> Void) {
        guard let index = model.exchanges.firstIndex(where: { $0.id == id }) else { return }
        change(&model.exchanges[index])
    }

    private func showHint(_ text: String) {
        let back = modeBeforeInput
        model.mode = .hint(text)
        Task {
            try? await Task.sleep(for: .seconds(3))
            if model.mode == .hint(text) { model.mode = back }
        }
    }

    /// Esc, ✕, or 20 quiet minutes: the conversation ends and the next question starts fresh.
    private func forget(because reason: String) {
        // Onboarding's chat isn't Case's conversation, so nothing closes it.
        guard !model.isOnboarding else { return }
        autoHide.cancel()
        endChat(because: reason)
        model.mode = .resting
        if confirmations.current == nil { panel.releaseKeyboard() }
    }

    private func forgetIfQuiet() {
        guard !model.isOnboarding, !model.exchanges.isEmpty, model.exchanges.last?.status != .working,
              ContinuousClock.now - lastActive > Self.forgetAfter else { return }
        endChat(because: "quiet")
    }

    /// The chat is over: the log says why, Claude forgets it, and the next question starts a new one. A chat that was
    /// deleted isn't mentioned again.
    private func endChat(because reason: String?) {
        if let reason, !model.exchanges.isEmpty {
            ActivityLog.record("chat ended", ["reason": .string(reason)], in: ActivityLog.Turn(chat: chatID, turn: ""))
        }
        model.exchanges = []
        continuing = nil
        chatID = UUID().uuidString
        window.currentChatID = nil
        restartClaude()
        refreshChats()
    }

    /// Claude starts over, one restart after another; questions asked meanwhile wait for it.
    private func restartClaude() {
        let previous = restarting
        restarting = Task {
            await previous?.value
            await freshClaude()
        }
    }

    /// Claude starts over; with new instructions when what it knows about the user changed.
    private func freshClaude() async {
        guard aboutYouChanged, let old = agent else {
            await agent?.reset()
            return
        }
        aboutYouChanged = false
        let fresh = ClaudeAgent(.init(instructions: Self.instructions, toolServer: toolConfig))
        agent = fresh
        await old.shutDown()
        try? await fresh.start()
    }

    private static var instructions: String { Instructions.main + Instructions.aboutUser(AboutYou().text) }

    /// Tucks a finished answer away after a quiet while, but keeps the conversation going.
    private func hideLater(_ id: UUID) {
        autoHide.start { [weak self] in
            guard let self else { return false }
            return model.isQuiet(showing: id) && !panel.frame.contains(NSEvent.mouseLocation)
        } hide: { [weak self] in
            guard let self else { return }
            model.mode = .resting
            if confirmations.current == nil { panel.releaseKeyboard() }
        }
    }
}

/// What the menu bar menu shows, kept up to date as Case starts, sets up and answers.
@Observable
final class MenuState {
    enum Phase {
        case starting, settingUp, ready
    }

    var phase = Phase.starting
    /// Nil until Case starts reading Downloads, which waits for setup.
    var watchesDownloads: Bool?
    /// A meeting is being recorded, so the menu offers to stop it.
    var isTakingMeetingNotes = false
}
