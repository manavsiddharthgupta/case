import AppKit
import ApplicationServices

/// The words in an app's front window, read through Accessibility (which Case already has), so it works
/// without changing any app setting. Password fields are never read.
public enum WindowText {
    public struct Page: Sendable, Equatable {
        public var app: String
        public var title: String
        public var text: String
        /// False when the window had more text than Case reads at once.
        public var isComplete: Bool
    }

    private static let longest = 40_000
    /// Enough for a long article; a huge page stops here rather than taking seconds.
    private static let mostElements = 8_000

    @concurrent
    public static func read(_ app: NSRunningApplication) async throws -> Page {
        let window = try await Accessibility.frontWindow(of: app)
        let content = walk(window.page ?? window.element, isWeb: window.page != nil)
        let text = tidy(content.text)
        guard !text.isEmpty else { throw ScreenError.empty(window.app) }
        return Page(app: window.app, title: window.title, text: String(text.prefix(longest)), isComplete: content.isComplete && text.count <= longest)
    }

    // MARK: Reading

    /// A piece of text, the paragraph (or other block) it belongs to, and where it sits on screen.
    struct Piece: Equatable {
        var text: String
        var block: Int
        var frame: CGRect
    }

    /// Every piece of text in reading order.
    private static func walk(_ top: AXUIElement, isWeb: Bool) -> (text: String, isComplete: Bool) {
        var pieces: [Piece] = [], stack = [(element: top, block: 0)], seen: Set<Accessibility.Element> = []
        while let (element, block) = stack.popLast(), seen.count < mostElements {
            guard seen.insert(Accessibility.Element(element: element)).inserted else { continue }
            let visited = seen.count
            let info = Accessibility.attributes(of: element)
            if info.isSecure { continue }
            if let words = text(of: info, isWeb: isWeb) { pieces.append(Piece(text: words, block: block, frame: info.frame)) }
            // A link sits inside its sentence; anything else starts its own block.
            let childBlock = info.role == "AXLink" ? block : visited
            // Reversed so the first child comes off the stack first.
            stack += info.children.reversed().map { ($0, childBlock) }
        }
        return (joined(pieces, isWeb: isWeb), stack.isEmpty)
    }

    /// Pieces of one paragraph join up, and so do blocks side by side on screen; anything else starts a new line.
    static func joined(_ pieces: [Piece], isWeb: Bool) -> String {
        var text = "", previous: Piece?
        for piece in pieces {
            defer { previous = piece }
            guard let last = previous else {
                text = piece.text
                continue
            }
            let touching = last.text.last?.isWhitespace == true || piece.text.first?.isWhitespace == true
            // Footnote marks like [2] and trailing punctuation are their own elements on a page.
            let isMark = piece.text.trimmingCharacters(in: .whitespaces).allSatisfy(\.isPunctuation)
                || last.text.last.map { "[(".contains($0) } == true
            if piece.block == last.block || (isWeb && isMark) {
                // A page's text carries its own spaces; separate labels in an app don't.
                if !isWeb, !touching { text += " " }
            } else if isSideBySide(last.frame, piece.frame) {
                if !touching { text += " " }
            } else {
                text += "\n"
            }
            text += piece.text
        }
        return text
    }

    /// Text scrolled out of view has no height, so only text that's showing counts.
    private static func isSideBySide(_ a: CGRect, _ b: CGRect) -> Bool {
        guard a.height > 0, b.height > 0 else { return false }
        return min(a.maxY, b.maxY) - max(a.minY, b.minY) > min(a.height, b.height) / 2
    }

    private static func text(of info: Accessibility.Attributes, isWeb: Bool) -> String? {
        // On a page, every visible word is a text element; buttons and pictures would repeat them.
        let words: String? = switch info.role {
        case kAXStaticTextRole, kAXTextFieldRole, kAXTextAreaRole: info.value
        case kAXButtonRole, kAXCheckBoxRole, kAXRadioButtonRole, kAXMenuButtonRole, kAXPopUpButtonRole, kAXImageRole:
            isWeb || !info.children.isEmpty ? nil : info.title ?? info.description
        default: nil
        }
        guard let words, !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return words
    }

    /// Pages mark each picture or control with U+FFFC; those go, and blank runs shrink.
    static func tidy(_ text: String) -> String {
        text.replacing("\u{FFFC}", with: "")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: "\n")
            .replacing(/\n{3,}/, with: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
