import AppKit
import ApplicationServices

public enum WindowText {
    public struct Page: Sendable, Equatable {
        public var app: String
        public var title: String
        public var text: String
        public var isComplete: Bool
        public var document: String? = nil
    }

    private static let longest = 40_000
    private static let mostElements = 8_000

    @concurrent
    public static func read(_ app: NSRunningApplication) async throws -> Page {
        let window = try await Accessibility.frontWindow(of: app)
        let content = walk(window.page ?? window.element, isWeb: window.page != nil)
        let text = tidy(content.text)
        guard !text.isEmpty else { throw ScreenError.empty(window.app) }
        return Page(app: window.app, title: window.title, text: String(text.prefix(longest)), isComplete: content.isComplete && text.count <= longest,
                    document: Accessibility.value(window.element, kAXDocumentAttribute))
    }

    // MARK: Reading

    struct Piece: Equatable {
        var text: String
        var block: Int
        var frame: CGRect
    }

    private static func walk(_ top: AXUIElement, isWeb: Bool) -> (text: String, isComplete: Bool) {
        var pieces: [Piece] = [], stack = [(element: top, block: 0)], seen: Set<Accessibility.Element> = []
        while let (element, block) = stack.popLast(), seen.count < mostElements {
            guard seen.insert(Accessibility.Element(element: element)).inserted else { continue }
            let visited = seen.count
            let info = Accessibility.attributes(of: element)
            if info.isSecure { continue }
            if let words = text(of: info, isWeb: isWeb) { pieces.append(Piece(text: words, block: block, frame: info.frame)) }
            let childBlock = info.role == "AXLink" ? block : visited
            stack += info.children.reversed().map { ($0, childBlock) }
        }
        return (joined(pieces, isWeb: isWeb), stack.isEmpty)
    }

    static func joined(_ pieces: [Piece], isWeb: Bool) -> String {
        var text = "", previous: Piece?
        for piece in pieces {
            defer { previous = piece }
            guard let last = previous else {
                text = piece.text
                continue
            }
            let touching = last.text.last?.isWhitespace == true || piece.text.first?.isWhitespace == true
            let isMark = piece.text.trimmingCharacters(in: .whitespaces).allSatisfy(\.isPunctuation)
                || last.text.last.map { "[(".contains($0) } == true
            if piece.block == last.block || (isWeb && isMark) {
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

    private static func isSideBySide(_ a: CGRect, _ b: CGRect) -> Bool {
        guard a.height > 0, b.height > 0 else { return false }
        return min(a.maxY, b.maxY) - max(a.minY, b.minY) > min(a.height, b.height) / 2
    }

    private static func text(of info: Accessibility.Attributes, isWeb: Bool) -> String? {
        let words: String? = switch info.role {
        case kAXStaticTextRole, kAXTextFieldRole, kAXTextAreaRole: info.value
        case kAXButtonRole, kAXCheckBoxRole, kAXRadioButtonRole, kAXMenuButtonRole, kAXPopUpButtonRole, kAXImageRole:
            isWeb || !info.children.isEmpty ? nil : info.title ?? info.description
        default: nil
        }
        guard let words, !words.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return words
    }

    static func tidy(_ text: String) -> String {
        text.replacing("\u{FFFC}", with: "")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .joined(separator: "\n")
            .replacing(/\n{3,}/, with: "\n\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
