import AppKit
import Brain
import Capture
import CaseCore
import Cleanup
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
import UniformTypeIdentifiers

final class Assistant {
    private static let hideAfter = Duration.seconds(30)
    private static let forgetAfter = Duration.seconds(20 * 60)
    nonisolated private static let log = Logger(subsystem: "com.manav.case", category: "assistant")

    private let model = NotchModel()
    let menu = MenuState()
    let window = WindowModel()
    var notchModel: NotchModel { model }
    private var chatID = UUID().uuidString
    private var continuing: ChatLog.Chat?
    private var aboutYouChanged = false
    private var installingParakeet = false
    private var holds: Task<Void, Never>?
    private var changeFades: Task<Void, Never>?
    private var toolConfig: String?
    private var restarting: Task<Void, Never>?
    private var ideasTask: Task<Void, Never>?
    private lazy var meetings = MeetingTaker(model: model)
    private let embedder = QwenEmbedder()
    private lazy var notes = try? NotesStore(embedder: embedder)
    private let places = FilePlaces()
    private let reminders = ReminderBook(hasReplied: Messages.hasReplied, downloads: Assistant.downloads)
    private var reminderCards: [ReminderCard] = []
    private let watched = WatchedApps()
    private var messageWatch = MessageWatch()
    private let confirmations = Confirmations()
    private let keyboard = Keyboard()
    private let speech = SpeechInput()
    private lazy var panel = NotchPanel(model: model, confirmations: confirmations)
    private let cursor = CursorPanel()
    private var agent: ClaudeAgent?
    private var toolServer: ToolServer?
    private var answering: Task<Void, Never>?
    private let autoHide = AutoHide(after: hideAfter)
    private var modeBeforeInput = NotchModel.Mode.resting
    private var lastActive = ContinuousClock.now
    private let setup = SetupFlow(system: .live())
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
        keyboard.onHotkey = { [weak self] action, at in self?.hotkey(action, at: at) }
        keyboard.onEscape = { [weak self] in self?.escape() ?? false }
        keyboard.onReturn = { [weak self] in self?.confirmWithReturn() ?? false }
        claimEscapeWhileNeeded()
        speech.onText = { [weak self] settled, draft in
            self?.model.heard = settled
            self?.model.heardDraft = draft
        }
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
        await startReminders()
        startMessageWatch()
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
        await startCapture()
    }

    func placePanel() {
        if let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main {
            panel.show(on: screen)
        }
    }

    // MARK: Menu

    var status: String {
        if model.isOnboarding { return "Getting to know you" }
        switch menu.phase {
        case .starting: return "Case is starting…"
        case .settingUp: return "Finishing setup"
        case .ready: return model.exchanges.last?.status == .working ? "Case is answering…" : "Case is ready"
        }
    }

    func askFromMenu() {
        if model.mode != .typing { startTyping() }
    }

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

    func toggleSampleRecording() {
        model.recording = model.recording == nil ? .sample : nil
    }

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
                case let command? where command.hasPrefix("fix:"):
                    guard let self, let meeting = self.window.meetings.first(where: { $0.id == self.window.openMeeting }) else { return }
                    self.change(meeting, as: String(command.dropFirst(4)))
                default: break
                }
            }
        }
        #endif
    }

    private func refreshMeetings() {
        window.meetings = meetings.rows()
        if let open = window.openMeeting, !window.meetings.contains(where: { $0.id == open }) { window.openMeeting = nil }
    }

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
        window.onChangeVocabulary = { [weak self] in self?.saveVocabulary($0) }
        window.onRetrySpeechModel = { [weak self] in Task { await self?.installParakeet() } }
        window.vocabulary = Vocabulary.saved
        window.onCompleteReminder = { [weak self] in self?.completeReminder($0) }
        window.onDeleteSmartReminder = { [weak self] in self?.deleteSmartReminder($0) }
        window.onAddWatchedApps = { [weak self] in self?.pickAppsToWatch() }
        window.onTurnWatchedApp = { [weak self] row, isOn in self?.turnWatchedApp(row, on: isOn) }
        window.onRemoveWatchedApp = { [weak self] in self?.removeWatchedApp($0) }
        refreshChats()
    }

    func refreshWindow(_ page: WindowModel.Page? = nil) {
        refreshChats()
        refreshReminders()
        refreshClaude()
        switch page ?? window.page {
        case .chat: refreshIdeas()
        case .notes: refreshNotes()
        case .meetings: refreshMeetings()
        case .reminders: break
        case .watchedApps: refreshWatchedApps()
        case .aboutYou: window.aboutYou = AboutYou().lines
        }
    }

    var openWindow: (() -> Void)?

    func show(_ page: WindowModel.Page) {
        window.page = page
        window.showsVocabulary = false
        if page == .notes { window.openNoteDay = nil }
        refreshWindow(page)
    }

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

    private func refreshNotes() {
        guard let notes else { return }
        let calendar = Calendar.current
        let today = Day(.now, in: calendar)
        Task {
            let days = (try? await notes.days(from: today.adding(-90, in: calendar), to: today)) ?? []
            window.notes = days.reversed().map { Self.noteDay($0, today: today, calendar: calendar) }
        }
    }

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

    private func saveVocabulary(_ entries: [VocabularyEntry]) {
        do {
            try Vocabulary.apply(entries)
        } catch {
            Self.log.error("The vocabulary wasn't saved: \(error.localizedDescription, privacy: .public)")
        }
    }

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
                if model.exchanges.isEmpty { restartClaude() }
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

    private func checkClaude() async {
        guard await ClaudeCLI.status() != .ready else { return }
        forget(because: "claude unavailable")
        setup.recheck()
        await setup.waitUntilReady()
        menu.phase = .ready
        refreshClaude(checkingCLI: false)
        if let held = setup.takeHeldQuestion() { ask(held) }
    }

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
        await installParakeet()
    }

    private func installParakeet() async {
        guard !Parakeet.isInstalled, !installingParakeet else { return }
        installingParakeet = true
        defer { installingParakeet = false }
        let total = Parakeet.downloadBytes
        window.speechModelDownload = SpeechModelDownload(received: 0, total: total)
        Self.log.info("Downloading Parakeet")
        do {
            try await Parakeet.install { fraction in
                let received = Int64(fraction * Double(total))
                Task { @MainActor [weak self] in
                    guard let self, let shown = window.speechModelDownload, !shown.failed,
                          received / 1_000_000 != shown.received / 1_000_000 else { return }
                    window.speechModelDownload = SpeechModelDownload(received: received, total: total)
                }
            }
            window.speechModelDownload = nil
            Self.log.info("Parakeet is ready")
        } catch {
            let received = window.speechModelDownload?.received ?? 0
            window.speechModelDownload = SpeechModelDownload(received: received, total: total, failed: true)
            Self.log.error("Parakeet didn't download: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func startAgent() async {
        let tools = Toolbox.tools(notes: notes, places: places, reminders: reminders, meetings: meetings.store, watched: watched) { [weak self] confirmation in await self?.confirm(confirmation) ?? false }
        let server = try? ToolServer(tools: tools)
        let config = try? await server?.start()
        toolServer = server
        toolConfig = config
        let agent = ClaudeAgent(.init(instructions: Self.instructions, toolServer: config))
        self.agent = agent
        try? await agent.start()
    }

    // MARK: Onboarding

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

    private func onboardingAsked(first: Bool) {
        guard model.mode == .conversation else { return }
        if first || panel.isKeyWindow { startTyping() }
    }

    private static var thisMac: Onboarding.Mac {
        let folders = ["/Applications", NSHomeDirectory() + "/Applications"]
        let apps = folders.flatMap { (try? FileManager.default.contentsOfDirectory(atPath: $0)) ?? [] }
        let names = Set(apps.filter { $0.hasSuffix(".app") }.map { String($0.dropLast(4)) }).sorted()
        return Onboarding.Mac(accountName: NSFullUserName(), apps: Array(names.prefix(200))) { await ClaudeCLI.status() }
    }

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

    private func hotkey(_ action: HotkeyGesture.Action, at time: Double) {
        switch action {
        case .tap: model.mode == .typing ? endInput() : startTyping()
        case .holdBegan, .holdEnded, .holdCancelled:
            let previous = holds
            holds = Task {
                await previous?.value
                switch action {
                case .holdBegan: startListening(pressedAt: time)
                case .holdEnded: await finishListening(releasedAt: time)
                default: cancelListening()
                }
            }
        }
    }

    private func beginInput(_ mode: NotchModel.Mode) {
        forgetIfQuiet()
        fileNotices.stepAside()
        modeBeforeInput = NotchModel.Mode.toComeBackTo(from: model.mode, before: modeBeforeInput)
        model.mode = mode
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

    private func startListening(pressedAt: Double) {
        model.heard = ""
        model.heardDraft = ""
        beginInput(.listening)
        meetings.asideBegan()
        speech.start(pressedAt: pressedAt)
        readScreenWords()
    }

    private func readScreenWords() {
        guard let app = NSWorkspace.shared.frontmostApplication, app != .current else { return }
        let terms = speech.screenTerms
        let generation = terms.generation
        Task.detached {
            let started = ContinuousClock.now
            guard let page = try? await WindowText.read(app) else { return }
            let documents = [page.document.flatMap(ScreenWords.documentName)].compactMap { $0 }
            let words = ScreenWords.terms(documents: documents, text: page.text, saved: Vocabulary.saved)
            terms.set(words, for: generation)
            let took = Int((ContinuousClock.now - started) / .milliseconds(1))
            Self.log.info("Read \(words.count, privacy: .public) words on screen in \(took, privacy: .public) ms")
        }
    }

    private func finishListening(releasedAt: Double) async {
        guard model.mode == .listening else { return }
        defer { meetings.asideEnded() }
        do {
            let answering = confirmations.current != nil
            let heard = try await speech.stop(releasedAt: releasedAt, cleaningUp: !answering)
            if answering {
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
        case .resting, .setup: return false
        }
        return true
    }

    private func escapeInOnboarding() -> Bool {
        switch model.mode {
        case .listening: cancelListening()
        case .typing: endInput()
        case .hint: model.mode = .conversation
        default: return false
        }
        return true
    }

    private func claimEscapeWhileNeeded() {
        keyboard.claimsEscape = withObservationTracking {
            !window.isKey && (confirmations.current != nil || Self.escapeCloses(model.mode, onboarding: model.isOnboarding))
        } onChange: {
            Task { @MainActor [weak self] in self?.claimEscapeWhileNeeded() }
        }
    }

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
        guard panel.isKeyWindow, confirmations.current != nil, confirmations.acceptsReturn else { return false }
        confirmations.answer(true)
        return true
    }

    // MARK: Conversation

    private func ask(_ question: String, source: String = "notch, typed", inNotch: Bool = true) {
        if onboarding.isRunning {
            model.mode = .conversation
            return onboarding.answer(question)
        }
        guard setup.isReady else { return hold(question) }
        Task {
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
            var answer = "", steps: [String] = []
            defer {
                if ActivityLog.currentTurn == turn { ActivityLog.endTurn() }
                refreshChats()
            }
            do {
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
            Control.hideCursor()
            await Control.switchBack()
            lastActive = .now
        }
    }

    private func followCursor() async {
        for await move in Control.cursorMoves() {
            switch move {
            case .to(let point): cursor.move(to: point, glide: Control.cursorGlide)
            case .away: cursor.hide()
            }
        }
    }

    private static func stamped(_ question: String) -> String {
        "[\(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide).year().hour().minute()))]\n\(question)"
    }

    // MARK: End of day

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
            await notes?.embedMissing()
        }
    }

    // MARK: Files from Downloads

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

    // MARK: Messages in watched apps

    private func startMessageWatch() {
        Task { [weak self] in
            while let self {
                await self.lookForMessages()
                // Banners stay up for about five seconds, so look often enough not to miss one
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func lookForMessages() async {
        // Asking Case to watch an app changes the list too, so keep the open page in step
        if window.page == .watchedApps { refreshWatchedApps() }
        let apps = await watched.watching
        guard !apps.isEmpty else { return }
        async let badges = DockBadges.current()
        async let banners = NotificationBanners.current()
        let seen = await banners.map { MessageWatch.Banner(id: $0.id, spoken: $0.spoken, title: $0.title, subtitle: $0.subtitle, body: $0.body) }
        let front = NSWorkspace.shared.frontmostApplication?.bundleIdentifier
        for news in messageWatch.update(badges: await badges, banners: seen, watching: apps, front: front) {
            var message = NoticeBoard.Message(bundleID: news.app.bundleID, app: news.app.name, count: news.count,
                                              sender: news.sender, text: news.text)
            if message.text == nil, news.app.bundleID == "com.apple.MobileSMS", let latest = try? await Messages.recent(1).first,
               latest.last.sender != "You" {
                message.sender = latest.last.sender
                message.text = latest.last.text
            }
            fileNotices.message(message)
        }
    }

    private func refreshWatchedApps() {
        Task {
            let rows = await watched.apps.map { app in
                let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID)
                return WatchedAppRow(id: app.bundleID, name: app.name, icon: url.map { NSWorkspace.shared.icon(forFile: $0.path) },
                                     isOn: app.isOn, isMissing: url == nil)
            }
            if window.watchedApps != rows { window.watchedApps = rows }
        }
    }

    private func pickAppsToWatch() {
        let panel = NSOpenPanel()
        panel.title = "Watch apps for messages"
        panel.prompt = "Watch"
        panel.message = "Pick the apps Case should watch for new messages."
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(filePath: "/Applications")
        NSApp.activate()
        guard panel.runModal() == .OK else { return }
        let apps = panel.urls.compactMap { url -> MessageWatch.App? in
            guard let bundleID = Bundle(url: url)?.bundleIdentifier else { return nil }
            let name = FileManager.default.displayName(atPath: url.path).replacing(/\.app$/, with: "")
            return MessageWatch.App(bundleID: bundleID, name: name)
        }
        Task {
            for app in apps where await watched.watch(app) {
                ActivityLog.record("app watched", ["app": .string(app.bundleID), "from": "window"])
            }
            refreshWatchedApps()
        }
    }

    private func turnWatchedApp(_ row: WatchedAppRow, on isOn: Bool) {
        if let index = window.watchedApps.firstIndex(where: { $0.id == row.id }) { window.watchedApps[index].isOn = isOn }
        Task {
            await watched.turn(row.id, on: isOn)
            ActivityLog.record(isOn ? "app watched" : "app unwatched", ["app": .string(row.id), "from": "window"])
            refreshWatchedApps()
        }
    }

    private func removeWatchedApp(_ row: WatchedAppRow) {
        window.watchedApps.removeAll { $0.id == row.id }
        Task {
            await watched.stop(row.id)
            ActivityLog.record("app removed from watched", ["app": .string(row.id), "from": "window"])
            refreshWatchedApps()
        }
    }

    // MARK: Reminders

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

    nonisolated private static func downloads() -> [ArrivedFile] {
        let keys: Set<URLResourceKey> = [.addedToDirectoryDateKey, .creationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: .downloadsDirectory, includingPropertiesForKeys: Array(keys))) ?? []
        return urls.compactMap { url in
            let values = try? url.resourceValues(forKeys: keys)
            return (values?.addedToDirectoryDate ?? values?.creationDate).map { ArrivedFile(name: url.lastPathComponent, created: $0) }
        }
    }

    // MARK: Files in answers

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

    private func forget(because reason: String) {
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

    private func restartClaude() {
        let previous = restarting
        restarting = Task {
            await previous?.value
            await freshClaude()
        }
    }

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

@Observable
final class MenuState {
    enum Phase {
        case starting, settingUp, ready
    }

    var phase = Phase.starting
    var watchesDownloads: Bool?
    var isTakingMeetingNotes = false
}
