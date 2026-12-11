import CaseCore
import Foundation

// Shows new messages as a card in the notch, one at a time, when the notch is free. A card stays until the user
// dismisses it (Esc), replies, or answers on their phone; ↑ tucks it behind a dot until ⌥⌘ is tapped. How a reply
// is written and sent comes from outside, so it works the same with any messaging app and with test fakes.
@MainActor
public final class MessageCards {
    public struct Actions {
        public typealias Compose = @MainActor (_ meaning: String, WhatsAppCards.Card) async throws -> String
        public typealias Send = @MainActor (_ text: String, _ chat: String) async throws -> Void

        public var compose: Compose
        public var send: Send

        public init(compose: @escaping Compose, send: @escaping Send) {
            self.compose = compose
            self.send = send
        }
    }

    public struct Timing {
        public var sentShowsFor = Duration.seconds(2)
        public var checkFreeEvery = Duration.seconds(1)
        public var retellAgeEvery = Duration.seconds(60)

        public init() {}
    }

    private let model: NotchModel
    private let actions: Actions
    private let timing: Timing
    private let isFree: () -> Bool
    private let takeKeyboard: () -> Void
    private let releaseKeyboard: () -> Void
    private let now: () -> Date
    private(set) var cards = WhatsAppCards()
    private var isHidden = false
    private var waiting: Task<Void, Never>?
    private var ageing: Task<Void, Never>?

    public init(model: NotchModel, actions: Actions, timing: Timing = Timing(), now: @escaping () -> Date = { .now },
                isFree: @escaping () -> Bool, takeKeyboard: @escaping () -> Void, releaseKeyboard: @escaping () -> Void) {
        self.model = model
        self.actions = actions
        self.timing = timing
        self.now = now
        self.isFree = isFree
        self.takeKeyboard = takeKeyboard
        self.releaseKeyboard = releaseKeyboard
        model.onWriteReply = { [weak self] in self?.startWriting() }
        model.onSendWrittenReply = { [weak self] in self?.compose($0) }
        model.onRetryReply = { [weak self] in self?.tryAgain() }
    }

    // MARK: Messages

    public func receive(_ message: WhatsAppMessage) {
        guard cards.receive(message, at: now()) else { return }
        refresh()
    }

    // The account was unlinked: every card goes.
    public func removeAll() {
        if cards.current?.reply == .writing { releaseKeyboard() }
        cards.removeAll()
        isHidden = false
        refresh()
    }

    // MARK: Keys

    public var keys: NotchKeyState.MessageCard? {
        guard let card = model.messageCard else { return nil }
        return card.reply == .writing ? .writing : .open
    }

    public func dismiss() {
        guard let card = cards.current else { return }
        if card.reply == .writing { releaseKeyboard() }
        cards.dismiss(card.id)
        refresh()
    }

    public func stopWriting() {
        set(.choosing)
        releaseKeyboard()
    }

    // ↑: the card waits behind a dot.
    public func hide() -> Bool {
        guard model.messageCard != nil else { return false }
        if cards.current?.reply == .writing { releaseKeyboard() }
        isHidden = true
        refresh()
        return true
    }

    // ⌥⌘ tap: a hidden card comes back first.
    public func bringBack() -> Bool {
        guard isHidden else { return false }
        isHidden = false
        refresh()
        if model.messageCard?.reply == .writing { takeKeyboard() }
        return true
    }

    // The user started a chat: the card comes back once the notch is free again; a reply on its way keeps going.
    public func stepAside() {
        guard model.messageCard != nil else { return }
        if cards.current?.reply == .writing { set(.choosing) }
        model.messageCard = nil
        waitForFreeNotch()
    }

    // MARK: Replying

    private func startWriting() {
        model.replyDraft = ""
        set(.writing)
        takeKeyboard()
    }

    // "Write a reply": the user's words are written up their way and sent straight away.
    private func compose(_ meaning: String) {
        guard let card = cards.current else { return }
        let meaning = meaning.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !meaning.isEmpty else { return }
        set(.composing(meaning: meaning), in: card.id)
        releaseKeyboard()
        Task { [weak self, actions] in
            do {
                let written = try await actions.compose(meaning, card)
                guard let self, self.cards.card(for: card.id)?.reply == .composing(meaning: meaning) else { return }
                self.send(written, in: card.id)
            } catch {
                self?.set(.failed(error.localizedDescription, retry: .compose(meaning: meaning)), in: card.id)
            }
        }
    }

    private func send(_ text: String, in chat: String) {
        set(.sending(text), in: chat)
        Task { [weak self, actions] in
            do {
                try await actions.send(text, chat)
                self?.sent(text, in: chat)
            } catch {
                self?.set(.failed(error.localizedDescription, retry: .send(text)), in: chat)
            }
        }
    }

    private func sent(_ text: String, in chat: String) {
        set(.sent(text), in: chat)
        Task { [weak self, timing] in
            try? await Task.sleep(for: timing.sentShowsFor)
            guard let self, self.cards.card(for: chat)?.reply == .sent(text) else { return }
            self.cards.finish(chat)
            self.refresh()
        }
    }

    // A failed send tries the same words again; a reply that couldn't be written is written again, with no retyping.
    private func tryAgain() {
        guard let card = cards.current, case .failed(_, let retry) = card.reply else { return }
        switch retry {
        case .compose(let meaning): compose(meaning)
        case .send(let text): send(text, in: card.id)
        }
    }

    private func set(_ reply: WhatsAppCards.Reply, in chat: String? = nil) {
        guard let chat = chat ?? cards.current?.id else { return }
        cards.setReply(reply, in: chat)
        refresh()
    }

    // MARK: Showing

    private func refresh() {
        if cards.current == nil { isHidden = false }
        model.isMessageCardHidden = isHidden
        guard let card = cards.current, !isHidden else {
            model.messageCard = nil
            return
        }
        guard model.messageCard != nil || isFree() else { return waitForFreeNotch() }
        model.messageCard = IncomingMessage(card, waiting: cards.waitingBehind, now: now())
        retellAgeWhileShown()
    }

    // "now" becomes "5 min" on a card left showing.
    private func retellAgeWhileShown() {
        guard ageing == nil else { return }
        ageing = Task { [weak self, timing] in
            while let self, !Task.isCancelled, self.model.messageCard != nil {
                try? await Task.sleep(for: timing.retellAgeEvery)
                guard let card = self.cards.current, let shown = self.model.messageCard, shown.id == card.message.id else { continue }
                self.model.messageCard?.time = IncomingMessage.age(of: card.message.time, now: self.now())
            }
            self?.ageing = nil
        }
    }

    private func waitForFreeNotch() {
        guard waiting == nil else { return }
        waiting = Task { [weak self, timing] in
            while let self, !Task.isCancelled, self.model.messageCard == nil, self.cards.current != nil, !self.isHidden {
                try? await Task.sleep(for: timing.checkFreeEvery)
                if self.isFree() { self.refresh() }
            }
            self?.waiting = nil
        }
    }
}

// MARK: What the card shows

extension IncomingMessage {
    init(_ card: WhatsAppCards.Card, waiting: Int, now: Date) {
        let message = card.message
        self.init(id: message.id, app: "WhatsApp", sender: message.senderName ?? message.chatName ?? "Someone",
                  group: message.isGroup ? message.chatName : nil, text: Self.text(of: message), time: Self.age(of: message.time, now: now),
                  reply: Self.reply(card.reply), waiting: waiting)
    }

    static func text(of message: WhatsAppMessage) -> String {
        let label = switch message.kind {
        case .text: ""
        case .photo: "Photo"
        case .voice: "Voice message"
        case .audio: "Audio"
        case .video: "Video"
        case .document: "File"
        case .sticker: "Sticker"
        case .location: "Location"
        case .contact: "Contact"
        }
        if label.isEmpty { return message.text }
        return message.text.isEmpty ? label : "\(label) · \(message.text)"
    }

    static func age(of time: Date, now: Date) -> String {
        let minutes = Int(now.timeIntervalSince(time) / 60)
        return minutes < 1 ? "now" : "\(minutes) min"
    }

    private static func reply(_ reply: WhatsAppCards.Reply) -> Reply {
        switch reply {
        case .choosing: .choosing
        case .writing: .writing
        case .composing: .composing
        case .sending(let text): .sending(text)
        case .sent(let text): .sent(text)
        case .failed(let reason, _): .failed(reason)
        }
    }
}
