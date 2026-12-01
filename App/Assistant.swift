import AppKit
import Brain
import Capture
import CaseCore
import Embeddings
import Hands
import Input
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
    private static let log = Logger(subsystem: "com.manav.case", category: "assistant")

    private let model = NotchModel()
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
        model.mode == .resting && model.reminder == nil && confirmations.current == nil
    } isPointedAt: { [unowned self] in
        panel.frame.contains(NSEvent.mouseLocation)
    }

    func start() async {
        placePanel()
        model.onSubmit = { [weak self] in self?.ask($0) }
        model.onClose = { [weak self] in self?.forget() }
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
        await onboard()
        await startAgent()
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

    func showSample(_ mode: NotchModel.Mode) {
        model.mode = mode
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

    // MARK: Setup

    /// An answer failed: if Claude Code was removed or signed out meanwhile, walk through setup again.
    private func checkClaude() async {
        guard await ClaudeCLI.status() != .ready else { return }
        forget()
        setup.recheck()
        await setup.waitUntilReady()
        if let held = setup.takeHeldQuestion() { ask(held) }
    }

    /// Setup shows once the notch is free; while the user types or talks, it waits behind them.
    private func showSetup(_ setup: Setup?) {
        if model.mode == .typing || model.mode == .listening {
            modeBeforeInput = SetupFlow.mode(showing: setup, over: modeBeforeInput, isReady: self.setup.isReady)
            return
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
        let tools = Toolbox.tools(notes: notes, places: places, reminders: reminders) { [weak self] confirmation in await self?.confirm(confirmation) ?? false }
        let server = try? ToolServer(tools: tools)
        let config = try? await server?.start()
        toolServer = server
        let instructions = Instructions.main + Instructions.aboutUser(AboutYou().text)
        let agent = ClaudeAgent(.init(instructions: instructions, toolServer: config))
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
        if model.mode != .typing, model.mode != .listening { modeBeforeInput = model.mode }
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
        speech.start()
    }

    private func finishListening() async {
        guard model.mode == .listening else { return }
        do {
            let heard = try await speech.stop()
            if confirmations.current != nil {
                confirmations.answer(spoken: heard)
                endInput()
            } else if heard.isEmpty {
                Self.log.info("Heard nothing")
                showHint("Didn't catch that. Hold ⌥⌘ while you speak.")
            } else {
                ask(heard)
            }
        } catch {
            Self.log.error("Listening failed: \(error.localizedDescription, privacy: .public)")
            showHint(error.localizedDescription)
        }
    }

    private func cancelListening() {
        guard model.mode == .listening else { return }
        speech.cancel()
        endInput()
    }

    // MARK: Keys

    private func escape() -> Bool {
        if confirmations.current != nil {
            confirmations.answer(false)
            return true
        }
        if model.isOnboarding { return escapeInOnboarding() }
        if fileNotices.escape() { return true }
        switch model.mode {
        case .listening: cancelListening()
        case .typing: model.exchanges.isEmpty ? endInput() : forget()
        case .conversation where model.exchanges.last?.status == .working:
            Control.stop()
            Task { await agent?.interrupt() }
        case .conversation, .meeting, .hint: forget()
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
            confirmations.current != nil || Self.escapeCloses(model.mode, onboarding: model.isOnboarding)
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
        case .listening, .typing, .conversation, .hint, .notice, .meeting: true
        }
    }

    private func confirmWithReturn() -> Bool {
        guard confirmations.current != nil, confirmations.acceptsReturn else { return false }
        confirmations.answer(true)
        return true
    }

    // MARK: Conversation

    private func ask(_ question: String) {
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
                if let held = setup.takeHeldQuestion() { answer(held) }
                return
            }
            answer(question)
        }
    }

    private func hold(_ question: String) {
        if model.mode == .typing || model.mode == .listening { panel.releaseKeyboard() }
        model.mode = .setup(setup.hold(question))
    }

    private func answer(_ question: String) {
        guard let agent else { return showHint("Case is still starting. Try again in a moment.") }
        autoHide.cancel()
        confirmations.denyAll()
        forgetIfQuiet()
        lastActive = .now
        Control.resume()
        let exchange = Exchange(question: question)
        model.exchanges.append(exchange)
        model.mode = .conversation
        ActivityLog.record("asked", ["question": .string(Redaction.hidingSecrets(in: question).text)])

        answering = Task {
            do {
                for try await event in agent.send(Self.stamped(question)) {
                    switch event {
                    case .text(let piece):
                        update(exchange.id) {
                            $0.answer += piece
                            $0.step = nil
                        }
                    case .tool(let name, let input):
                        let label = Toolbox.label(for: name, input: input)
                        update(exchange.id) {
                            $0.steps.append(label)
                            $0.step = label
                        }
                    }
                }
                update(exchange.id) { $0.status = .done }
                record(exchange.id, "answered")
                // Typed questions keep the keyboard, so the follow-up box is ready to type into.
                if panel.isKeyWindow, model.mode == .conversation { beginInput(.typing) }
                hideLater(exchange.id)
            } catch AgentError.cancelled {
                update(exchange.id) { $0.status = .stopped }
                record(exchange.id, "stopped")
                hideLater(exchange.id)
            } catch {
                update(exchange.id) { $0.status = .failed(error.localizedDescription) }
                record(exchange.id, "failed", error: error.localizedDescription)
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

    private func record(_ id: UUID, _ event: String, error: String? = nil) {
        guard let exchange = model.exchanges.first(where: { $0.id == id }) else { return }
        let answer = Redaction.hidingSecrets(in: exchange.answer).text
        var details: [String: JSON] = ["answer": .string(answer), "steps": .array(exchange.steps.map(JSON.string))]
        if let error { details["error"] = .string(error) }
        ActivityLog.record(event, details)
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
    private func forget() {
        // Onboarding's chat isn't Case's conversation, so nothing closes it.
        guard !model.isOnboarding else { return }
        autoHide.cancel()
        model.exchanges = []
        model.mode = .resting
        if confirmations.current == nil { panel.releaseKeyboard() }
        Task { await agent?.reset() }
    }

    private func forgetIfQuiet() {
        guard !model.isOnboarding, !model.exchanges.isEmpty, model.exchanges.last?.status != .working,
              ContinuousClock.now - lastActive > Self.forgetAfter else { return }
        model.exchanges = []
        Task { await agent?.reset() }
    }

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
