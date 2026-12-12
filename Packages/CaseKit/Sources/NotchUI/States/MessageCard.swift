import CaseCore
import SwiftUI

// A message that arrived in another app, shown in the notch as a heads-up. The user replies from the chat.
public struct IncomingMessage: Equatable, Identifiable {
    public var id: String
    public var app: String
    public var sender: String
    public var group: String?
    public var text: String
    public var time: String
    public var waiting: Int

    public init(id: String, app: String, sender: String, group: String? = nil, text: String, time: String, waiting: Int = 0) {
        self.id = id
        self.app = app
        self.sender = sender
        self.group = group
        self.text = text
        self.time = time
        self.waiting = waiting
    }

    var context: String {
        let more = waiting > 0 ? "\(waiting) more" : nil
        return [app, group.map { "in \($0)" }, time, more].compactMap(\.self).joined(separator: " · ")
    }
}

struct MessageCard: View {
    var message: IncomingMessage

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                StatusDot(color: Theme.accent)
                Text(message.sender).font(Theme.title).foregroundStyle(Theme.ink).lineLimit(1)
                Spacer(minLength: 12)
                Text(message.context).font(Theme.detail).foregroundStyle(Theme.faint).lineLimit(1)
            }
            Group {
                Text(message.text)
                    .font(Theme.reading)
                    .foregroundStyle(Theme.readingInk)
                    .lineSpacing(3)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 5) {
                    Text("Tap or hold")
                    Kbd("⌥⌘")
                    Text("to reply ·")
                    Kbd("↑")
                    Text("to hide")
                }
                .font(Theme.detail)
                .foregroundStyle(Theme.faint)
                .lineLimit(1)
            }
            .padding(.leading, Theme.dot + 10)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(message.app) message from \(message.sender)")
    }
}

// Which message the user is replying to, above what they say, like a quoted reply in WhatsApp.
struct ReplyQuote: View {
    var message: WhatsAppMessage

    var body: some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 1).fill(Theme.accent).frame(width: 2, height: 16)
            Image(systemName: "arrowshape.turn.up.left.fill").font(.system(size: 9)).foregroundStyle(Theme.accent)
            (Text(Self.who(message)).foregroundStyle(Theme.ink) + Text("  " + Self.words(message)).foregroundStyle(Theme.muted))
                .font(.system(size: 12))
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.leading, Theme.dot + 10)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Replying to \(Self.who(message)): \(Self.words(message))")
    }

    static func who(_ message: WhatsAppMessage) -> String {
        let sender = message.senderName ?? message.chatName ?? "Someone"
        guard message.isGroup, let group = message.chatName, group != sender else { return sender }
        return "\(sender) in \(group)"
    }

    static func words(_ message: WhatsAppMessage) -> String {
        IncomingMessage.text(of: message).split(whereSeparator: \.isNewline).joined(separator: " ")
    }
}
