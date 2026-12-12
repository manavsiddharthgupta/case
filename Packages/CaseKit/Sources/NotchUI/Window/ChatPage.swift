import AppKit
import CaseCore
import SwiftUI

struct ChatPage: View {
    let model: NotchModel
    let window: WindowModel
    let confirmations: Confirmations

    var body: some View {
        if model.exchanges.isEmpty || model.isOnboarding {
            HomeScreen(model: model, window: window)
        } else {
            VStack(spacing: 0) {
                TopBar(model: model, window: window)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 34) {
                        ForEach(model.exchanges) { exchange in
                            TurnView(exchange: exchange, model: model, confirmations: confirmations,
                                     isLatest: exchange.id == model.exchanges.last?.id)
                        }
                    }
                    .frame(maxWidth: WindowStyle.column, alignment: .leading)
                    .padding(.horizontal, 48)
                    .padding(.top, 28)
                    .padding(.bottom, 24)
                    .frame(maxWidth: .infinity)
                }
                .defaultScrollAnchor(.bottom)
                .defaultScrollAnchor(.bottom, for: .sizeChanges)
                .fadesAboveBox()
                Composer(model: model, window: window, placeholder: "Ask a follow-up")
                    .padding(.horizontal, 48)
                    .padding(.bottom, 20)
                    .padding(.top, 8)
            }
        }
    }
}

private struct TopBar: View {
    let model: NotchModel
    let window: WindowModel

    var body: some View {
        PageHeader(title: ChatLog.title(model.exchanges.first?.question ?? ""), detail: started) {
            Menu {
                Button("New Chat") { window.onNewChat() }
                if let current {
                    Divider()
                    Button("Delete Chat", role: .destructive) { window.onDeleteChat(current) }
                }
            } label: {
                Image(systemName: "ellipsis").foregroundStyle(Theme.muted).frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More")
            .accessibilityLabel("More")
        }
    }

    private var started: String {
        let when = FriendlyDate.day(current?.started ?? window.now(), now: window.now(), calendar: .current)
        let relative = ["Today", "Yesterday"].contains { when.hasPrefix($0) }
        return "Started " + (relative ? when.prefix(1).lowercased() + when.dropFirst() : when)
    }

    private var current: ChatLog.Chat? {
        window.chats.first { $0.id == window.currentChatID }
    }
}

private struct TurnView: View {
    let exchange: Exchange
    let model: NotchModel
    let confirmations: Confirmations
    let isLatest: Bool

    // An approval waiting in the answer being written is answered here too, with a click; Return and Esc typed in the
    // window stay the window's.
    private var approvalPrompt: ApprovalPrompt? {
        guard isLatest, confirmations.current != nil, exchange.waitingApproval != nil else { return nil }
        return ApprovalPrompt(acceptsReturn: false, onAnswer: confirmations.answer)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let quote = exchange.repliesTo {
                ReplyQuote(quote: quote)
            }
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                StatusDot(color: exchange.status == .working ? Theme.accent : Theme.muted, pulsing: exchange.status == .working)
                Text(exchange.question)
                    .font(Theme.reading)
                    .tracking(Theme.readingTracking)
                    .foregroundStyle(Theme.questionInk)
                    .textSelection(.enabled)
            }
            VStack(alignment: .leading, spacing: 10) {
                AnswerView(exchange: exchange, lookUpFile: model.lookUpFile, onOpenFile: model.onOpenFile, approvalPrompt: approvalPrompt)
                    .textSelection(.enabled)
                if !exchange.used.isEmpty, exchange.status != .working { UsedLine(used: exchange.used) }
            }
            .padding(.leading, Theme.dot + 10)
        }
    }
}

struct UsedLine: View {
    var used: [ChatLog.Used]
    @State private var isOpen = false

    private var summary: String {
        let people = used.filter { $0.kind == .person }.map(\.title)
        let notes = used.count(where: { $0.kind == .note })
        return (people + (notes == 0 ? [] : [notes == 1 ? "1 note" : "\(notes) notes"])).joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { isOpen.toggle() } label: {
                HStack(spacing: 6) {
                    Text("Used").foregroundStyle(Theme.faint)
                    Text(summary).foregroundStyle(Theme.muted).lineLimit(1)
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right").font(.system(size: 8.5, weight: .semibold)).foregroundStyle(Theme.faint)
                }
                .font(.system(size: 11.5))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("What Case looked up before answering")
            if isOpen {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(used.enumerated()), id: \.offset) { _, item in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Image(systemName: item.kind == .person ? "person" : "list.bullet.rectangle").font(.system(size: 11))
                                .foregroundStyle(Theme.faint).frame(width: 16)
                            Text(item.title).font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.ink).fixedSize()
                            Text(item.text).font(.system(size: 12.5)).foregroundStyle(Theme.muted).lineLimit(2)
                            Spacer(minLength: 6)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                    }
                }
                .background(WindowStyle.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line.opacity(0.8)))
                .textSelection(.enabled)
            }
        }
    }
}

private struct Composer: View {
    let model: NotchModel
    @Bindable var window: WindowModel
    var placeholder: String

    private var isWorking: Bool { model.exchanges.last?.status == .working }

    var body: some View {
        ChatBox(text: $window.draft, placeholder: model.isOnboarding ? "Case is getting to know you in the notch…" : placeholder,
                hint: "Return to ask · ⇧ Return for a new line", sendHelp: "Ask (Return)", isDisabled: model.isOnboarding,
                isWorking: isWorking, showsTalk: true, onStop: window.onStop, onSend: send)
    }

    private func send() {
        let text = window.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isWorking, !model.isOnboarding else { return }
        window.draft = ""
        window.onAsk(text)
    }
}

private struct HomeScreen: View {
    let model: NotchModel
    let window: WindowModel

    var body: some View {
        ZStack(alignment: .top) {
            RadialGradient(colors: [Theme.accent.opacity(0.13), .clear], center: .top, startRadius: 0, endRadius: 420)
                .frame(height: 420)
                .allowsHitTesting(false)
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                VStack(spacing: 10) {
                    Text(greeting)
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(Theme.ink)
                    Text(window.now().formatted(.dateTime.weekday(.wide).day().month(.wide)))
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.muted)
                }
                Composer(model: model, window: window, placeholder: "Ask Case, or tell it what to do…")
                    .padding(.top, 30)
                IdeaRow(spacing: 8) {
                    ForEach(model.isOnboarding ? [] : window.ideas, id: \.self) { idea in
                        Button { window.onAsk(idea) } label: {
                            Text(idea)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.muted)
                                .lineLimit(1)
                                .padding(.horizontal, 12)
                                .frame(height: 28)
                                .overlay(Capsule().strokeBorder(Theme.line))
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: WindowStyle.column, minHeight: 28)
                .animation(.easeOut(duration: 0.25), value: window.ideas)
                .padding(.top, 24)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 48)
        }
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: window.now())
        let part = hour < 5 ? "Good evening" : hour < 12 ? "Good morning" : hour < 17 ? "Good afternoon" : "Good evening"
        return window.name.isEmpty ? part : "\(part), \(window.name)"
    }
}

private struct IdeaRow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = fitting(subviews, in: proposal.width)
        let width = sizes.map(\.width).reduce(0, +) + spacing * CGFloat(max(sizes.count - 1, 0))
        return CGSize(width: width, height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let sizes = fitting(subviews, in: bounds.width)
        let width = sizes.map(\.width).reduce(0, +) + spacing * CGFloat(max(sizes.count - 1, 0))
        var x = bounds.midX - width / 2
        for (index, subview) in subviews.enumerated() {
            guard index < sizes.count else {
                subview.place(at: CGPoint(x: -10_000, y: -10_000), anchor: .center, proposal: .unspecified)
                continue
            }
            subview.place(at: CGPoint(x: x, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(sizes[index]))
            x += sizes[index].width + spacing
        }
    }

    private func fitting(_ subviews: Subviews, in width: CGFloat?) -> [CGSize] {
        var sizes: [CGSize] = []
        var used: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            let next = used + (sizes.isEmpty ? 0 : spacing) + size.width
            if let width, next > width { break }
            sizes.append(size)
            used = next
        }
        return sizes
    }
}
