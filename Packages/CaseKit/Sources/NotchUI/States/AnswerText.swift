import AppKit
import SwiftUI

/// An answer's text split into what the notch draws differently: paragraphs, lists with their markers hanging
/// to the left, quotes, which are drafts the user may send, and code: those two get a card of their own with Copy.
enum AnswerBlock: Equatable {
    struct Item: Equatable {
        /// "•" for any bullet, or the number as written, like "2.".
        var marker: String
        var text: String
        /// 0 for a top-level item, 1 for one under it, and so on.
        var level: Int
    }

    case paragraph(String)
    case list([Item])
    case quote(String)
    /// A command or code, kept exactly as written.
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
                // Headings aren't asked for; if one comes, it reads as a bold line of its own.
                flush()
                blocks.append(.paragraph("**\(heading.output.1)**"))
            } else if !items.isEmpty, line.first == " " {
                // A wrapped list item continues on an indented line.
                items[items.count - 1].text += " " + line.trimmingCharacters(in: .whitespaces)
            } else {
                if !items.isEmpty || quote != nil { flush() }
                paragraph.append(line)
            }
        }
        flush()
        // A block still open when the answer ends, as it streams in, shows what has come so far.
        if let lines = code { blocks.append(.code(lines.joined(separator: "\n"))) }
        return blocks
    }
}

/// The answer's words, drawn for reading at a glance: a little larger than the rest of the notch, with air
/// between letters and lines, and paragraphs set apart by space rather than a whole empty line.
struct AnswerText: View {
    var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.paragraphGap) {
            ForEach(Array(AnswerBlock.blocks(text).enumerated()), id: \.offset) { _, block in
                switch block {
                case .paragraph(let words):
                    Self.words(words)
                case .list(let items):
                    VStack(alignment: .leading, spacing: Theme.itemGap) {
                        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                            HStack(alignment: .firstTextBaseline, spacing: 7) {
                                Text(item.marker)
                                    .font(Theme.reading)
                                    .monospacedDigit()
                                    .foregroundStyle(Theme.muted)
                                    .frame(minWidth: 10, alignment: .leading)
                                Self.words(item.text)
                            }
                            .padding(.leading, CGFloat(item.level) * 16)
                        }
                    }
                case .quote(let draft):
                    QuoteCard(text: draft)
                case .code(let code):
                    QuoteCard(text: code, isCode: true)
                }
            }
        }
        .textSelection(.enabled)
    }

    static func words(_ text: String) -> some View {
        Text(styled(text))
            .font(Theme.reading)
            .tracking(Theme.readingTracking)
            .lineSpacing(Theme.readingLineSpacing)
            .foregroundStyle(Theme.readingInk)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// Inline markdown, with bold set to semibold: full bold, white on black, reads heavier than it is.
    static func styled(_ text: String) -> AttributedString {
        var styled = AnswerView.markdown(text)
        for run in styled.runs where run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true {
            styled[run.range].font = Theme.readingStrong
            styled[run.range].inlinePresentationIntent?.remove(.stronglyEmphasized)
        }
        return styled
    }

    /// What Copy puts on the clipboard: the words without their markdown.
    static func plain(_ text: String) -> String {
        String(AnswerView.markdown(text).characters)
    }
}

/// A draft message or a command from the answer, set apart so it's clear what to send or run, with Copy.
private struct QuoteCard: View {
    var text: String
    var isCode = false
    @State private var copied = false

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
            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(isCode ? text : AnswerText.plain(text), forType: .string)
                copied = true
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    copied = false
                }
            } label: {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(copied ? Theme.accent : Theme.faint)
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Copy")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Theme.raised, in: RoundedRectangle(cornerRadius: 12))
    }
}
