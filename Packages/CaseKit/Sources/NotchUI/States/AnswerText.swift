import AppKit
import SwiftUI

enum AnswerBlock: Equatable {
    struct Item: Equatable {
        var marker: String
        var text: String
        var level: Int
    }

    case paragraph(String)
    case list([Item])
    case quote(String)
    case code(String)

    static func blocks(_ text: String) -> [AnswerBlock] {
        var blocks: [AnswerBlock] = []
        var paragraph: [String] = []
        var items: [Item] = []
        var quote: [String]?
        var code: [String]?

        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            if !items.isEmpty { blocks.append(.list(items)) }
            if let lines = quote {
                let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { blocks.append(.quote(text)) }
            }
            paragraph = []
            items = []
            quote = nil
        }

        for line in text.components(separatedBy: "\n") {
            if line.wholeMatch(of: /\s*```.*/) != nil {
                if let lines = code {
                    blocks.append(.code(lines.joined(separator: "\n")))
                    code = nil
                } else {
                    flush()
                    code = []
                }
            } else if code != nil {
                code?.append(line)
            } else if let quoted = line.wholeMatch(of: /\s*>\s?(.*)/) {
                if quote == nil { flush() }
                quote = (quote ?? []) + [String(quoted.output.1)]
            } else if let item = line.wholeMatch(of: /( *)([-*•+]|\d{1,3}[.)])\s+(.+)/) {
                if items.isEmpty { flush() }
                let marker = item.output.2.first?.isNumber == true ? String(item.output.2) : "•"
                items.append(Item(marker: marker, text: String(item.output.3), level: min(item.output.1.count / 2, 2)))
            } else if line.trimmingCharacters(in: .whitespaces).isEmpty {
                flush()
            } else if let heading = line.wholeMatch(of: /\s*#{1,6}\s+(.+)/) {
                flush()
                blocks.append(.paragraph("**\(heading.output.1)**"))
            } else if !items.isEmpty, line.first == " " {
                items[items.count - 1].text += " " + line.trimmingCharacters(in: .whitespaces)
            } else {
                if !items.isEmpty || quote != nil { flush() }
                paragraph.append(line)
            }
        }
        flush()
        if let lines = code { blocks.append(.code(lines.joined(separator: "\n"))) }
        return blocks
    }
}

struct AnswerText: View {
    var text: String

    enum Piece: Equatable {
        /// Paragraphs and lists next to each other, selectable in one drag.
        case text([AnswerBlock])
        case card(AnswerBlock)
    }

    static func pieces(_ blocks: [AnswerBlock]) -> [Piece] {
        var pieces: [Piece] = []
        for block in blocks {
            switch block {
            case .quote, .code:
                pieces.append(.card(block))
            case .paragraph, .list:
                if case .text(let run) = pieces.last {
                    pieces[pieces.count - 1] = .text(run + [block])
                } else {
                    pieces.append(.text([block]))
                }
            }
        }
        return pieces
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.paragraphGap) {
            ForEach(Array(Self.pieces(AnswerBlock.blocks(text)).enumerated()), id: \.offset) { _, piece in
                switch piece {
                case .text(let blocks):
                    SelectableText(text: Self.selectable(blocks))
                        .frame(maxWidth: .infinity, alignment: .leading)
                case .card(.quote(let draft)):
                    QuoteCard(text: draft)
                case .card(.code(let code)):
                    QuoteCard(text: code, isCode: true)
                case .card:
                    EmptyView()
                }
            }
        }
    }

    static func words(_ text: String) -> some View {
        Text(styled(text))
            .font(Theme.reading)
            .tracking(Theme.readingTracking)
            .lineSpacing(Theme.readingLineSpacing)
            .foregroundStyle(Theme.readingInk)
            .fixedSize(horizontal: false, vertical: true)
    }

    static func styled(_ text: String) -> AttributedString {
        var styled = AnswerView.markdown(text)
        for run in styled.runs where run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true {
            styled[run.range].font = Theme.readingStrong
            styled[run.range].inlinePresentationIntent?.remove(.stronglyEmphasized)
        }
        return styled
    }

    static func plain(_ text: String) -> String {
        String(AnswerView.markdown(text).characters)
    }

    /// The whole answer as plain text, the way it reads on screen: emphasis marks dropped,
    /// list markers and code kept, blocks separated by a blank line.
    static func copyable(_ text: String) -> String {
        AnswerBlock.blocks(AnswerView.spaced(text)).map { block in
            switch block {
            case .paragraph(let words), .quote(let words): plain(words)
            case .code(let code): code
            case .list(let items):
                items.map { String(repeating: "  ", count: $0.level) + "\($0.marker) " + plain($0.text) }
                    .joined(separator: "\n")
            }
        }
        .joined(separator: "\n\n")
    }

}

private struct QuoteCard: View {
    var text: String
    var isCode = false

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Group {
                if isCode {
                    Text(text).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.readingInk).lineSpacing(3)
                } else {
                    AnswerText.words(text)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            CopyButton(text: isCode ? text : AnswerText.plain(text))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12))
    }
}

struct CopyButton: View {
    var text: String
    var help = "Copy"
    var size: CGFloat = 11
    @State private var copied = false

    var body: some View {
        Button {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                copied = false
            }
        } label: {
            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(copied ? Theme.accent : Theme.faint)
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(copied ? "Copied" : help)
        .accessibilityLabel(help)
    }
}
