import SwiftUI

/// The latest turn of the conversation, with typing and listening on the line at the bottom.
/// Earlier turns stay in Claude's memory but aren't shown. The question stays pinned while a long answer scrolls.
struct ChatCard: View {
    @Bindable var model: NotchModel
    @FocusState private var focused: Bool
    /// How tall the question and the line below are now, so the answer gets the rest of the notch's room.
    @State private var questionHeight = Theme.lineHeight
    @State private var inputHeight = Theme.lineHeight
    /// Which edges of a long answer have more text past them, to fade there instead of cutting a line in half.
    @State private var hidden = EdgeFade.Edges()

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.inputGap) {
            if let latest = model.exchanges.last {
                VStack(alignment: .leading, spacing: Theme.questionGap) {
                    header(latest)
                        .onGeometryChange(for: CGFloat.self, of: \.size.height) { questionHeight = $0 }
                    ScrollView {
                        AnswerView(exchange: latest, lookUpFile: model.lookUpFile, onOpenFile: model.onOpenFile)
                            .padding(.leading, Theme.dot + 10)
                            .padding(.trailing, 18)
                            .padding(.vertical, hidden.scrolls ? EdgeFade.inset : 0)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .id(latest.id)
                    .onScrollGeometryChange(for: EdgeFade.Edges.self, of: EdgeFade.Edges.init) { _, edges in hidden = edges }
                    .edgeFade(hidden)
                    .scrollBounceBehavior(.basedOnSize)
                    .defaultScrollAnchor(.bottom)
                    .defaultScrollAnchor(.bottom, for: .sizeChanges)
                    .frame(maxHeight: Theme.longestAnswer(screenHeight: model.screenHeight, notchHeight: model.notchSize.height,
                                                          besides: questionHeight + inputHeight))
                    .fixedSize(horizontal: false, vertical: true)
                    if model.isOnboarding, case .failed = latest.status {
                        HStack {
                            Spacer()
                            Button("Try again", action: model.onRetry).buttonStyle(.primary)
                        }
                    }
                }
            }
            input
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { inputHeight = $0 }
        }
    }

    /// What the turn is about: the question asked, or in onboarding, a title above the user's last answer, with no ✕
    /// since onboarding can't be closed.
    @ViewBuilder private func header(_ latest: Exchange) -> some View {
        let working = latest.status == .working
        VStack(alignment: .leading, spacing: Theme.questionGap) {
            if model.isOnboarding {
                Line(dot: Theme.accent, pulsing: working) {
                    Text("Getting to know you").font(Theme.title).foregroundStyle(Theme.ink)
                } trailing: {
                    EmptyView()
                }
            }
            if !latest.question.isEmpty {
                Line(dot: working && !model.isOnboarding ? Theme.accent : Theme.muted, pulsing: working && !model.isOnboarding) {
                    Text(latest.question)
                        .font(Theme.reading)
                        .tracking(Theme.readingTracking)
                        .foregroundStyle(Theme.questionInk)
                        .lineLimit(3)
                } trailing: {
                    if !model.isOnboarding { closeButton }
                }
            }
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
                TextField(placeholder, text: $model.draft, axis: .vertical)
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
            if model.isOnboarding {
                // Nothing to stop or close in onboarding: the line only says how to answer, once there's a question.
                if model.exchanges.last?.status == .done {
                    HStack(spacing: 5) {
                        Text("Tap")
                        Kbd("⌥⌘")
                        Text("to answer · hold to talk")
                    }
                    .font(Theme.detail)
                    .foregroundStyle(Theme.faint)
                    .padding(.leading, Theme.dot + 10)
                }
            } else if let last = model.exchanges.last {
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

    private var placeholder: String {
        model.isOnboarding ? "Type your answer" : model.exchanges.isEmpty ? "Ask Case" : "Ask a follow-up"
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

/// Everything under the question: what Claude is doing, the answer with its files, and how it ended.
struct AnswerView: View {
    var exchange: Exchange
    var lookUpFile: (String) -> FileLookup
    var onOpenFile: (URL) -> Void
    @State private var showsAllFiles = false
    /// More cards than this fold into a "7 more files" row, so a long list never takes over the card.
    private let cardLimit = 3

    var body: some View {
        let mentions = FileMentions(exchange.answer, lookUp: lookUpFile)
        VStack(alignment: .leading, spacing: 8) {
            if !mentions.text.isEmpty {
                AnswerText(text: Self.spaced(mentions.text))
            }
            let shown = showsAllFiles ? mentions.files : Array(mentions.files.prefix(cardLimit))
            ForEach(shown, id: \.self) { file in
                FileCard(file: file, onOpen: onOpenFile)
            }
            if mentions.files.count > shown.count {
                MoreFilesButton(count: mentions.files.count - shown.count) { showsAllFiles = true }
            }
            status
        }
        .animation(.easeOut(duration: 0.25), value: exchange.step)
    }

    /// One line that swaps as Claude works: "Thinking…", then each tool. It hides while Claude writes.
    @ViewBuilder private var status: some View {
        switch exchange.status {
        case .working where exchange.answer.isEmpty || exchange.step != nil:
            Text(exchange.step ?? "Thinking…")
                .lineLimit(1)
                .font(Theme.detail)
                .tracking(Theme.detailTracking)
                .foregroundStyle(Theme.muted)
                .id(exchange.step)
                // Gone at once: fading in place, it would sit over the answer that has already moved up into its room.
                .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 6)), removal: .identity))
        case .stopped:
            Text("Stopped").font(Theme.detail).foregroundStyle(Theme.muted)
        case .failed(let message):
            Text(message).font(Theme.detail).foregroundStyle(Theme.danger)
        case .working, .done:
            EmptyView()
        }
    }

    static func markdown(_ text: String) -> AttributedString {
        let spaced = Self.spaced(text)
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: spaced, options: options)) ?? AttributedString(spaced)
    }

    /// Paragraphs one empty line apart, with nothing empty below the last, however the answer arrived.
    static func spaced(_ text: String) -> String {
        text.replacing(/\n[ \t]*(?:\n[ \t]*)+\n/, with: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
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
