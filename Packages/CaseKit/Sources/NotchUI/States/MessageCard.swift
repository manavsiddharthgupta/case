import SwiftUI

public struct IncomingMessage: Equatable, Identifiable {
    public enum Reply: Equatable {
        case choosing
        case sending(String, secondsLeft: Int)
        case sent(String)
        case failed(String)
    }

    public var id: String
    public var app: String
    public var sender: String
    public var group: String?
    public var text: String
    public var time: String
    public var replies: [String]
    public var reply: Reply
    public var waiting: Int

    public init(id: String, app: String, sender: String, group: String? = nil, text: String, time: String, replies: [String] = [],
                reply: Reply = .choosing, waiting: Int = 0) {
        self.id = id
        self.app = app
        self.sender = sender
        self.group = group
        self.text = text
        self.time = time
        self.replies = replies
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
    var onReply: (String) -> Void = { _ in }
    var onWrite: () -> Void = {}
    var onUndo: () -> Void = {}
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
        case .choosing where message.replies.isEmpty:
            HStack(spacing: 8) {
                StatusDot(color: Theme.muted, pulsing: true)
                Text("Thinking of replies…").font(WindowStyle.small).foregroundStyle(Theme.faint)
                Spacer(minLength: 8)
                writeLink
            }
        case .choosing:
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    replyButtons.fixedSize()
                    Spacer(minLength: 8)
                    writeLink
                }
                VStack(alignment: .leading, spacing: 6) {
                    VStack(alignment: .leading, spacing: 6) { replyButtons }
                    writeLink.padding(.top, 2)
                }
            }
        case .sending(let reply, let secondsLeft):
            HStack(spacing: 10) {
                Text("Sending \u{201C}\(reply)\u{201D} in \(secondsLeft)s").font(WindowStyle.small).foregroundStyle(Theme.muted).lineLimit(1)
                LinkText(title: "Undo", color: Theme.accent, action: onUndo).font(WindowStyle.small)
                Spacer(minLength: 0)
            }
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

    private var replyButtons: some View {
        ForEach(message.replies.prefix(3), id: \.self) { reply in
            Button(reply) { onReply(reply) }.buttonStyle(.ghost).multilineTextAlignment(.leading)
        }
    }

    private var writeLink: some View {
        LinkText(title: "Write a reply", action: onWrite).font(WindowStyle.small).fixedSize()
    }
}
