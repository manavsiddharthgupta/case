import SwiftUI

/// The latest turn of the conversation, with typing and listening on the line at the bottom.
/// Earlier turns stay in Claude's memory but aren't shown. The question stays pinned while a long answer scrolls.
struct ChatCard: View {
    @Bindable var model: NotchModel
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let latest = model.exchanges.last {
                VStack(alignment: .leading, spacing: 8) {
                    Line(dot: latest.status == .working ? Theme.accent : Theme.muted, pulsing: latest.status == .working) {
                        Text(latest.question).lineLimit(3)
                    } trailing: {
                        closeButton
                    }
                    ScrollView {
                        AnswerView(exchange: latest)
                            .padding(.leading, Theme.dot + 10)
                            .padding(.trailing, 18)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .id(latest.id)
                    .scrollBounceBehavior(.basedOnSize)
                    .defaultScrollAnchor(.bottom)
                    .defaultScrollAnchor(.bottom, for: .sizeChanges)
                    .frame(maxHeight: Theme.longestAnswer)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }
            input
        }
    }

    /// Always the same height, so switching between the hint and the follow-up box doesn't move the card.
    private var input: some View {
        inputLine.frame(minHeight: Theme.lineHeight, alignment: .leading)
    }

    @ViewBuilder private var inputLine: some View {
        switch model.mode {
        case .typing:
            Line(dot: Theme.ink) {
                TextField(model.exchanges.isEmpty ? "Ask Case" : "Ask a follow-up", text: $model.draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...5)
                    .focused($focused)
                    .onSubmit(submit)
                    .onAppear { focused = true }
            } trailing: {
                CardIcon(name: "return")
            }
        case .listening:
            Line(dot: Theme.danger, pulsing: true) {
                Text(model.heard.isEmpty ? "Listening…" : model.heard)
                    .foregroundStyle(model.heard.isEmpty ? Theme.muted : Theme.ink)
                    .lineLimit(4)
            } trailing: {
                LevelBars(level: model.level)
            }
        default:
            if let last = model.exchanges.last {
                HStack(spacing: 5) {
                    if last.status == .working {
                        Kbd("esc")
                        Text("to stop")
                    } else {
                        Text("Tap")
                        Kbd("⌥⌘")
                        Text("to follow up · hold to talk")
                    }
                }
                .font(Theme.detail)
                .foregroundStyle(Theme.faint)
                    .padding(.leading, Theme.dot + 10)
            }
        }
    }

    private var closeButton: some View {
        Button(action: model.onClose) {
            CardIcon(name: "xmark")
        }
        .buttonStyle(.plain)
    }

    private func submit() {
        let text = model.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        model.draft = ""
        model.onSubmit(text)
    }
}

/// Everything under the question: steps, the answer, and how it ended.
private struct AnswerView: View {
    var exchange: Exchange

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !exchange.steps.isEmpty {
                FlowLayout {
                    ForEach(exchange.steps.indices, id: \.self) { index in
                        let isCurrent = exchange.status == .working && index == exchange.steps.count - 1
                        SourceTag(text: exchange.steps[index], color: isCurrent ? Theme.accent : Theme.muted)
                    }
                }
            }
            if !exchange.answer.isEmpty {
                Text(Self.markdown(exchange.answer))
                    .font(Theme.body)
                    .foregroundStyle(Theme.ink)
                    .textSelection(.enabled)
            }
            status
        }
    }

    @ViewBuilder private var status: some View {
        switch exchange.status {
        case .working where exchange.answer.isEmpty && exchange.steps.isEmpty:
            Text("Thinking…").font(Theme.detail).foregroundStyle(Theme.faint)
        case .stopped:
            Text("Stopped").font(Theme.detail).foregroundStyle(Theme.muted)
        case .failed(let message):
            Text(message).font(Theme.detail).foregroundStyle(Theme.danger)
        case .working, .done:
            EmptyView()
        }
    }

    private static func markdown(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: text, options: options)) ?? AttributedString(text)
    }
}

private struct Line<Content: View, Trailing: View>: View {
    var dot: Color
    var pulsing = false
    @ViewBuilder var content: Content
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            StatusDot(color: dot, pulsing: pulsing)
            content.frame(maxWidth: .infinity, alignment: .leading)
            trailing
        }
        .font(Theme.body)
        .foregroundStyle(Theme.ink)
    }
}

private struct CardIcon: View {
    var name: String

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(Theme.faint)
            .frame(width: 12)
    }
}

private struct LevelBars: View {
    var level: Double
    private let shape: [Double] = [0.5, 0.8, 1, 0.8, 0.5]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(shape.indices, id: \.self) { index in
                Capsule()
                    .fill(Theme.danger)
                    .frame(width: 2.5, height: 3 + 11 * level * shape[index])
            }
        }
        .frame(height: 14)
        .animation(.easeOut(duration: 0.1), value: level)
    }
}

/// A short line that goes away by itself, like "Didn't catch that".
struct HintView: View {
    var text: String

    var body: some View {
        Line(dot: Theme.muted) {
            Text(text).foregroundStyle(Theme.muted)
        } trailing: {
            EmptyView()
        }
    }
}
