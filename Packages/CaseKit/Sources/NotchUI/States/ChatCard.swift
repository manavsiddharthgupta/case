import ImageIO
import SwiftUI

struct ChatCard: View {
    @Bindable var model: NotchModel
    @FocusState private var focused: Bool
    @State private var questionHeight = Theme.lineHeight
    @State private var inputHeight = Theme.lineHeight

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.inputGap) {
            if let latest = model.exchanges.last {
                VStack(alignment: .leading, spacing: Theme.questionGap) {
                    header(latest)
                        .onGeometryChange(for: CGFloat.self, of: \.size.height) { questionHeight = $0 }
                    AnswerScroll(exchange: latest, model: model,
                                 room: Theme.longestAnswer(screenHeight: model.screenHeight, notchHeight: model.notchSize.height,
                                                           besides: questionHeight + inputHeight))
                        .id(latest.id)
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
            if let screenshot = latest.screenshot {
                ScreenshotChip(url: screenshot).padding(.leading, Theme.dot + 10)
            }
        }
    }

    private var input: some View {
        inputLine.frame(minHeight: Theme.lineHeight, alignment: .leading)
    }

    @ViewBuilder private var inputLine: some View {
        switch model.mode {
        case .typing:
            VStack(alignment: .leading, spacing: Theme.questionGap) {
                if let screenshot = model.screenshot {
                    ScreenshotChip(url: screenshot) { model.screenshot = nil }
                        .padding(.leading, Theme.dot + 10)
                }
                typingLine
            }
        case .listening:
            Line(dot: Theme.danger, pulsing: true) {
                if model.heard.isEmpty, model.heardDraft.isEmpty {
                    NewestLines(text: "Listening…", limit: 4)
                        .foregroundStyle(Theme.muted)
                } else {
                    NewestLines(text: model.heard, draft: model.heardDraft, limit: 4)
                        .foregroundStyle(Theme.ink)
                }
            } trailing: {
                SoundBars(level: model.level, color: Theme.danger)
            }
        default:
            if model.isOnboarding {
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

    private var typingLine: some View {
        Line(dot: Theme.ink) {
            TextField(placeholder, text: $model.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...5)
                .focused($focused)
                .onSubmit(submit)
                .onKeyPress(.return, phases: .down) { press in
                    guard press.modifiers.contains(.shift) else { return .ignored }
                    NSApp.sendAction(#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), to: nil, from: nil)
                    return .handled
                }
                .onAppear { focused = true }
        } trailing: {
            CardIcon(name: "return")
        }
    }

    private var placeholder: String {
        if model.isOnboarding { return "Type your answer" }
        if model.screenshot != nil { return "Ask about this screenshot" }
        return model.exchanges.isEmpty ? "Ask Case" : "Ask a follow-up"
    }

    private var closeButton: some View {
        Button(action: model.onClose) {
            CardIcon(name: "xmark")
        }
        .buttonStyle(.plain)
    }

    private func submit() {
        let text = model.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || model.screenshot != nil else { return }
        model.draft = ""
        model.onSubmit(text)
    }
}

struct AnswerView: View {
    var exchange: Exchange
    var lookUpFile: (String) -> FileLookup
    var onOpenFile: (URL) -> Void
    @State private var showsAllFiles = false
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

    @ViewBuilder private var status: some View {
        switch exchange.status {
        case .working where exchange.answer.isEmpty || exchange.step != nil:
            Text(exchange.step ?? "Thinking…")
                .lineLimit(1)
                .font(Theme.detail)
                .tracking(Theme.detailTracking)
                .foregroundStyle(Theme.muted)
                .id(exchange.step)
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

    static func spaced(_ text: String) -> String {
        text.replacing(/\n[ \t]*(?:\n[ \t]*)+\n/, with: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

private struct AnswerScroll: View {
    var exchange: Exchange
    var model: NotchModel
    var room: CGFloat
    @State private var hidden = EdgeFade.Edges()

    var body: some View {
        ScrollView {
            AnswerView(exchange: exchange, lookUpFile: model.lookUpFile, onOpenFile: model.onOpenFile)
                .padding(.leading, Theme.dot + 10)
                .padding(.trailing, 18)
                .padding(.vertical, hidden.scrolls ? EdgeFade.inset : 0)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onScrollGeometryChange(for: EdgeFade.Edges.self, of: EdgeFade.Edges.init) { _, edges in hidden = edges }
        .edgeFade(hidden)
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(.bottom)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .frame(maxHeight: room)
        .fixedSize(horizontal: false, vertical: true)
    }
}

struct NewestLines: View {
    var text: String
    var draft = ""
    var limit: Int
    @State private var fullHeight: CGFloat = 0
    @State private var shownHeight: CGFloat = 0

    var body: some View {
        shown
            .lineLimit(limit)
            .frame(maxWidth: .infinity, alignment: .leading)
            .hidden()
            .onGeometryChange(for: CGFloat.self, of: \.size.height) { shownHeight = $0 }
            .overlay(alignment: .bottomLeading) {
                shown
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self, of: \.size.height) { fullHeight = $0 }
            }
            .clipped()
            .edgeFade(EdgeFade.Edges(top: fullHeight > shownHeight + 1 ? 0.5 : 0))
    }

    private var shown: Text {
        guard !draft.isEmpty else { return Text(text) }
        let space = text.isEmpty || text.last?.isWhitespace == true || draft.first?.isWhitespace == true ? "" : " "
        return Text(text) + Text(space + draft).foregroundStyle(Theme.muted)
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

/// A screenshot going with the question: a small picture of it, and an × to leave it out when `onRemove` is given.
struct ScreenshotChip: View {
    var url: URL
    var onRemove: (() -> Void)?
    @State private var thumbnail: NSImage?

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if let thumbnail {
                    Image(nsImage: thumbnail).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Theme.raised
                }
            }
            .frame(width: 44, height: 28)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.line))
            Text("Screenshot")
                .font(Theme.detail)
                .tracking(Theme.detailTracking)
                .foregroundStyle(Theme.muted)
            if let onRemove {
                Button(action: onRemove) {
                    CardIcon(name: "xmark")
                }
                .buttonStyle(.plain)
                .help("Don't send the screenshot")
            }
        }
        .task(id: url) { thumbnail = await Self.thumbnail(of: url) }
    }

    @concurrent
    private static func thumbnail(of url: URL) async -> NSImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 120,
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }
}
