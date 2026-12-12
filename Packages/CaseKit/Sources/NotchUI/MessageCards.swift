import CaseCore
import Foundation

// Shows new messages as a heads-up card in the notch, one at a time, when the notch is free. The user replies from the
// chat: tapping or holding ⌥⌘ while a card shows hands its message to the chat. A card stays until the user dismisses it
// (Esc) or replies; ↑ tucks it behind a dot until ⌥⌘ is tapped.
@MainActor
public final class MessageCards {
    public struct Timing {
        public var checkFreeEvery = Duration.seconds(1)
        public var retellAgeEvery = Duration.seconds(60)

        public init() {}
    }

    private let model: NotchModel
    private let timing: Timing
    private let isFree: () -> Bool
    private let now: () -> Date
    private(set) var cards = WhatsAppCards()
    private var isHidden = false
    private var waiting: Task<Void, Never>?
    private var ageing: Task<Void, Never>?

    public init(model: NotchModel, timing: Timing = Timing(), now: @escaping () -> Date = { .now }, isFree: @escaping () -> Bool) {
        self.model = model
        self.timing = timing
        self.now = now
        self.isFree = isFree
    }

    // MARK: Messages

    public func receive(_ message: WhatsAppMessage) {
        guard cards.receive(message, at: now()) else { return }
        refresh()
    }

    // The account was unlinked: every card goes.
    public func removeAll() {
        cards.removeAll()
        isHidden = false
        refresh()
    }

    // MARK: Keys

    public var isShown: Bool { model.messageCard != nil }

    public func dismiss() {
        guard let card = cards.current else { return }
        cards.dismiss(card.id)
        refresh()
    }

    // ↑: the card waits behind a dot.
    public func hide() -> Bool {
        guard isShown else { return false }
        isHidden = true
        refresh()
        return true
    }

    // ⌥⌘ tap: a hidden card comes back first.
    public func bringBack() -> Bool {
        guard isHidden else { return false }
        isHidden = false
        refresh()
        return true
    }

    // The user started a chat: the card makes way, and comes back once the notch is free again unless they replied.
    // Returns the message the user was looking at, so the chat knows what a reply is to.
    @discardableResult
    public func stepAside() -> WhatsAppMessage? {
        guard isShown, let card = cards.current else { return nil }
        model.messageCard = nil
        waitForFreeNotch()
        return card.message
    }

    // Case sent a reply in that chat from the chat: its card is answered.
    public func replied(in chat: String) {
        cards.dismiss(chat)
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
        guard isShown || isFree() else { return waitForFreeNotch() }
        model.messageCard = IncomingMessage(card, waiting: cards.waitingBehind, now: now())
        retellAgeWhileShown()
    }

    // "now" becomes "5 min" on a card left showing.
    private func retellAgeWhileShown() {
        guard ageing == nil else { return }
        ageing = Task { [weak self, timing] in
            while let self, !Task.isCancelled, self.isShown {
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
            while let self, !Task.isCancelled, !self.isShown, self.cards.current != nil, !self.isHidden {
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
                  waiting: waiting)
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
}
