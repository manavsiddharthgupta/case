import SwiftUI

// A message that arrived in another app, shown in the notch: the user says what to reply, and Case writes and sends it.
public struct IncomingMessage: Equatable, Identifiable {
    public enum Reply: Equatable {
        case choosing
        case writing
        case composing
        case sending(String)
        case sent(String)
        case failed(String)
    }

    public var id: String
    public var app: String
    public var sender: String
    public var group: String?
    public var text: String
    public var time: String
    public var reply: Reply
    public var waiting: Int

    public init(id: String, app: String, sender: String, group: String? = nil, text: String, time: String, reply: Reply = .choosing,
                waiting: Int = 0) {
        self.id = id
        self.app = app
        self.sender = sender
        self.group = group
        self.text = text
        self.time = time
        self.reply = reply
        self.waiting = waiting
    }

    var context: String {
        let more = waiting > 0 ? "\(waiting) more" : nil
        return [app, group.map { "in \($0)" }, time, more].compactMap(\.self).joined(separator: " · ")
    }
}

struct MessageCard: View {
    var message: IncomingMessage
    @Binding var draft: String
    var onWrite: () -> Void = {}
    var onSendWritten: (String) -> Void = { _ in }
    var onTryAgain: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                StatusDot(color: Theme.accent)
                Text(message.sender).font(Theme.title).foregroundStyle(Theme.ink).lineLimit(1)
                Spacer(minLength: 12)
                Text(message.context).font(Theme.detail).foregroundStyle(Theme.faint).lineLimit(1)
            }
            Text(message.text)
                .font(Theme.reading)
                .foregroundStyle(Theme.readingInk)
                .lineSpacing(3)
                .lineLimit(4)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.leading, Theme.dot + 10)
            footer.padding(.leading, Theme.dot + 10)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(message.app) message from \(message.sender)")
    }

    @ViewBuilder private var footer: some View {
        switch message.reply {
        case .choosing:
            HStack {
                Button("Write a reply", action: onWrite).buttonStyle(.ghost)
                Spacer(minLength: 0)
            }
        case .writing:
            ReplyField(draft: $draft, onSend: onSendWritten)
        case .composing:
            working("Writing it…")
        case .sending(let reply):
            working("Sending \u{201C}\(reply)\u{201D}")
        case .sent(let reply):
            Label("Sent \u{201C}\(reply)\u{201D}", systemImage: "checkmark").font(WindowStyle.small).foregroundStyle(Theme.muted).lineLimit(1)
        case .failed(let reason):
            HStack(spacing: 10) {
                Text(reason).font(WindowStyle.small).foregroundStyle(Theme.danger).lineLimit(2)
                Spacer(minLength: 8)
                Button("Try again", action: onTryAgain).buttonStyle(.ghost)
            }
        }
    }

    private func working(_ words: String) -> some View {
        HStack(spacing: 8) {
            StatusDot(color: Theme.muted, pulsing: true)
            Text(words).font(WindowStyle.small).foregroundStyle(Theme.muted).lineLimit(1)
            Spacer(minLength: 0)
        }
    }

}

// Where the user says what they mean; Case writes it in their words and sends it.
private struct ReplyField: View {
    @Binding var draft: String
    var onSend: (String) -> Void
    @FocusState private var focused: Bool

    private var canSend: Bool { !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                TextField("", text: $draft, prompt: Text("What should it say?").foregroundStyle(Theme.faint), axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(Theme.reading)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(1...4)
                    .focused($focused)
                    .onSubmit { if canSend { onSend(draft) } }
                    .onAppear { focused = true }
                CardIcon(name: "return")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.accent.opacity(0.6)))
            // ↑ only hides the card while the box is empty; once something's typed it moves the cursor.
            HStack(spacing: 5) {
                Text("Case writes it your way and sends it" + (draft.isEmpty ? " ·" : ""))
                Group {
                    Kbd("↑")
                    Text("to hide")
                }
                .opacity(draft.isEmpty ? 1 : 0)
                .accessibilityHidden(!draft.isEmpty)
            }
            .font(Theme.detail)
            .foregroundStyle(Theme.faint)
        }
    }
}
