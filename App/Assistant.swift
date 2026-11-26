import AppKit
import Brain
import CaseCore
import Input
import NotchUI
import os
import Tools

/// Connects the hotkey, voice, notch and Claude.
final class Assistant {
    private static let autoHide = Duration.seconds(45)
    private static let forgetAfter = Duration.seconds(20 * 60)
    private static let log = Logger(subsystem: "com.manav.case", category: "assistant")

    private let model = NotchModel()
    private let confirmations = Confirmations()
    private let keyboard = Keyboard()
    private let speech = SpeechInput()
    private lazy var panel = NotchPanel(model: model, confirmations: confirmations)
    private var agent: ClaudeAgent?
    private var toolServer: ToolServer?
    private var answering: Task<Void, Never>?
    private var autoHiding: Task<Void, Never>?
    /// What to go back to when typing or listening ends without a question.
    private var modeBeforeInput = NotchModel.Mode.resting
    private var lastActive = ContinuousClock.now
    private var waitingForClaude: Task<Void, Never>?

    func start() async {
        placePanel()
        model.onSubmit = { [weak self] in self?.ask($0) }
        model.onClose = { [weak self] in self?.forget() }
        keyboard.onHotkey = { [weak self] in self?.hotkey($0) }
        keyboard.onEscape = { [weak self] in self?.escape() ?? false }
        keyboard.onReturn = { [weak self] in self?.confirmWithReturn() ?? false }
        speech.onText = { [weak self] in self?.model.heard = $0 }
        speech.onLevel = { [weak self] in self?.model.level = $0 }

        Task { await prepareSpeech() }
        await waitForAccessibility()
        keyboard.start()
        await waitForClaude()
        await startAgent()
    }

    func placePanel() {
        if let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 }) ?? NSScreen.main {
            panel.show(on: screen)
        }
    }

    func showSample(_ mode: NotchModel.Mode) {
        model.mode = mode
    }

    func confirm(_ confirmation: Confirmation) async -> Bool {
        let hadKeyboard = panel.isKeyWindow
        panel.takeKeyboard()
        defer { if !hadKeyboard, confirmations.current == nil, model.mode != .typing { panel.releaseKeyboard() } }
        return await confirmations.ask(confirmation)
    }

    // MARK: Setup

    private func waitForAccessibility() async {
        guard !Keyboard.isAllowed else { return }
        showSetup(Setup(title: "Case needs Accessibility", detail: "So ⌥⌘ works from any app", action: "Allow")) {
            Keyboard.askForAccess()
        }
        while !Keyboard.isAllowed {
            try? await Task.sleep(for: .seconds(1))
        }
        endSetup()
    }

    /// Shows how to install or sign in to Claude Code until it's ready. Returns at once when it already is.
    private func waitForClaude() async {
        if let waitingForClaude { return await waitingForClaude.value }
        let waiting = Task {
            while true {
                switch await ClaudeCLI.status() {
                case .ready:
                    return endSetup()
                case .notInstalled:
                    showSetup(Setup(title: "Case needs Claude Code", detail: "Install it, then Case connects by itself", action: "Install")) {
                        NSWorkspace.shared.open(URL(string: "https://code.claude.com/docs/en/setup")!)
                    }
                case .signedOut:
                    showSetup(Setup(title: "Sign in to Claude Code", detail: "Run claude auth login in Terminal", action: "Open Terminal")) {
                        NSWorkspace.shared.openApplication(at: URL(filePath: "/System/Applications/Utilities/Terminal.app"), configuration: .init())
                    }
                }
                try? await Task.sleep(for: .seconds(3))
            }
        }
        waitingForClaude = waiting
        await waiting.value
        waitingForClaude = nil
    }

    /// An answer failed: if Claude Code was removed or signed out meanwhile, walk through setup again.
    private func checkClaude() async {
        guard await ClaudeCLI.status() != .ready else { return }
        await waitForClaude()
        forget()
    }

    /// Doesn't cover what you're typing or saying; it shows once you're done.
    private func showSetup(_ setup: Setup, action: @escaping () -> Void) {
        model.onSetupAction = action
        if model.mode == .typing || model.mode == .listening {
            modeBeforeInput = .setup(setup)
        } else {
            model.mode = .setup(setup)
        }
    }

    private func endSetup() {
        if case .setup = model.mode { model.mode = .resting }
        if case .setup = modeBeforeInput { modeBeforeInput = .resting }
    }

    private func prepareSpeech() async {
        do {
            try await speech.prepare()
        } catch {
            Self.log.error("Speech isn't ready: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func startAgent() async {
        let tools = Toolbox.tools { [weak self] confirmation in await self?.confirm(confirmation) ?? false }
        let server = try? ToolServer(tools: tools)
        let config = try? await server?.start()
        toolServer = server
        let agent = ClaudeAgent(.init(instructions: Instructions.main, toolServer: config))
        self.agent = agent
        try? await agent.start()
    }

    // MARK: Hotkey

    private func hotkey(_ action: HotkeyGesture.Action) {
        if case .setup = model.mode { return }
        switch action {
        case .tap: model.mode == .typing ? endInput() : startTyping()
        case .holdBegan: startListening()
        case .holdEnded: Task { await finishListening() }
        case .holdCancelled: cancelListening()
        }
    }

    private func beginInput(_ mode: NotchModel.Mode) {
        autoHiding?.cancel()
        forgetIfQuiet()
        if model.mode != .typing, model.mode != .listening { modeBeforeInput = model.mode }
        model.mode = mode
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
        switch model.mode {
        case .listening: cancelListening()
        case .typing: model.exchanges.isEmpty ? endInput() : forget()
        case .conversation where model.exchanges.last?.status == .working: Task { await agent?.interrupt() }
        case .conversation, .notice, .meeting, .hint: forget()
        case .resting, .setup: return false
        }
        return true
    }

    private func confirmWithReturn() -> Bool {
        guard confirmations.current != nil, confirmations.acceptsReturn else { return false }
        confirmations.answer(true)
        return true
    }

    // MARK: Conversation

    private func ask(_ question: String) {
        guard let agent else { return showHint("Case is still starting. Try again in a moment.") }
        autoHiding?.cancel()
        confirmations.denyAll()
        forgetIfQuiet()
        lastActive = .now
        let exchange = Exchange(question: question)
        model.exchanges.append(exchange)
        model.mode = .conversation

        answering = Task {
            do {
                for try await event in agent.send(question) {
                    switch event {
                    case .text(let piece): update(exchange.id) { $0.answer += piece }
                    case .tool(let name, let input): update(exchange.id) { $0.steps.append(Toolbox.label(for: name, input: input)) }
                    }
                }
                update(exchange.id) { $0.status = .done }
                // Typed questions keep the keyboard, so the follow-up box is ready to type into.
                if panel.isKeyWindow, model.mode == .conversation { beginInput(.typing) }
                hideLater(exchange.id)
            } catch AgentError.cancelled {
                update(exchange.id) { $0.status = .stopped }
            } catch {
                update(exchange.id) { $0.status = .failed(error.localizedDescription) }
                await checkClaude()
            }
            lastActive = .now
        }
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
        autoHiding?.cancel()
        model.exchanges = []
        model.mode = .resting
        if confirmations.current == nil { panel.releaseKeyboard() }
        Task { await agent?.reset() }
    }

    private func forgetIfQuiet() {
        guard !model.exchanges.isEmpty, model.exchanges.last?.status != .working,
              ContinuousClock.now - lastActive > Self.forgetAfter else { return }
        model.exchanges = []
        Task { await agent?.reset() }
    }

    /// Tucks a finished answer away after a while, but keeps the conversation going.
    private func hideLater(_ id: UUID) {
        autoHiding?.cancel()
        autoHiding = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.autoHide)
                let isIdle = model.mode == .conversation || (model.mode == .typing && model.draft.isEmpty)
                guard !Task.isCancelled, model.exchanges.last?.id == id, isIdle else { return }
                if !panel.frame.contains(NSEvent.mouseLocation) {
                    model.mode = .resting
                    if confirmations.current == nil { panel.releaseKeyboard() }
                    return
                }
            }
        }
    }
}
