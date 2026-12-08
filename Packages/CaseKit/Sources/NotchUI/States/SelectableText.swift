import AppKit
import SwiftUI

/// Read-only text that can be selected from its first word to its last in one drag.
/// SwiftUI only selects inside a single `Text`, so an answer drawn as one `Text` per
/// paragraph could only ever be copied a paragraph at a time.
struct SelectableText: NSViewRepresentable {
    var text: NSAttributedString

    func makeNSView(context: Context) -> NSTextView {
        let view = NSTextView(usingTextLayoutManager: false)
        view.isEditable = false
        view.isSelectable = true
        view.isRichText = false
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.selectedTextAttributes = [.backgroundColor: NSColor(Theme.accent).withAlphaComponent(0.3)]
        view.linkTextAttributes = [.foregroundColor: NSColor(Theme.accent), .cursor: NSCursor.pointingHand]
        view.setAccessibilityRole(.staticText)
        return view
    }

    func updateNSView(_ view: NSTextView, context: Context) {
        guard let storage = view.textStorage, !storage.isEqual(to: text) else { return }
        let selection = view.selectedRanges
        storage.setAttributedString(text)
        // Keep what the user selected while an answer is still coming in.
        let length = storage.length
        let kept = selection.map(\.rangeValue).filter { NSMaxRange($0) <= length }
        view.selectedRanges = kept.isEmpty ? [NSValue(range: NSRange(location: length, length: 0))] : kept.map(NSValue.init)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: NSTextView, context: Context) -> CGSize? {
        guard let container = view.textContainer, let layout = view.layoutManager else { return nil }
        let proposed = proposal.width.flatMap { $0.isFinite ? $0 : nil }
        container.containerSize = CGSize(width: proposed ?? .greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        layout.ensureLayout(for: container)
        let used = layout.usedRect(for: container)
        return CGSize(width: proposed ?? ceil(used.width), height: ceil(used.height))
    }
}

extension AnswerText {
    /// Paragraphs and lists as one string, drawn the way the separate SwiftUI views drew them.
    static func selectable(_ blocks: [AnswerBlock]) -> NSAttributedString {
        let result = NSMutableAttributedString()
        for (index, block) in blocks.enumerated() {
            let isLast = index == blocks.count - 1
            switch block {
            case .paragraph(let words):
                let style = paragraphStyle(after: isLast ? 0 : Theme.paragraphGap)
                result.append(inline(words.replacingOccurrences(of: "\n", with: "\u{2028}"), style: style))
                if !isLast { result.append(NSAttributedString(string: "\n", attributes: base(style))) }
            case .list(let items):
                for (number, item) in items.enumerated() {
                    let isLastItem = number == items.count - 1
                    let gap = isLastItem ? (isLast ? 0 : Theme.paragraphGap) : Theme.itemGap
                    let indent = CGFloat(item.level) * 16
                    let style = paragraphStyle(after: gap, indent: indent, hanging: indent + markerWidth)
                    var marker = base(style)
                    marker[.foregroundColor] = NSColor(Theme.muted)
                    marker[.font] = NSFont.monospacedDigitSystemFont(ofSize: readingSize, weight: .regular)
                    result.append(NSAttributedString(string: item.marker + "\t", attributes: marker))
                    result.append(inline(item.text, style: style))
                    if !(isLast && isLastItem) { result.append(NSAttributedString(string: "\n", attributes: base(style))) }
                }
            case .quote, .code:
                continue
            }
        }
        return result
    }

    private static let readingSize: CGFloat = 14
    /// The marker column: SwiftUI drew markers at least 10 wide with 7 between marker and text.
    private static let markerWidth: CGFloat = 17

    private static func paragraphStyle(after gap: CGFloat, indent: CGFloat = 0, hanging: CGFloat? = nil) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = Theme.readingLineSpacing
        style.paragraphSpacing = gap
        style.firstLineHeadIndent = indent
        style.headIndent = hanging ?? indent
        if let hanging { style.tabStops = [NSTextTab(textAlignment: .left, location: hanging)] }
        return style
    }

    private static func base(_ style: NSParagraphStyle) -> [NSAttributedString.Key: Any] {
        [
            .font: NSFont.systemFont(ofSize: readingSize),
            .foregroundColor: NSColor(Theme.readingInk),
            .kern: Theme.readingTracking,
            .paragraphStyle: style,
        ]
    }

    private static func inline(_ text: String, style: NSParagraphStyle) -> NSAttributedString {
        let styled = AnswerView.markdown(text)
        let result = NSMutableAttributedString()
        for run in styled.runs {
            var attributes = base(style)
            let intent = run.inlinePresentationIntent ?? []
            if intent.contains(.stronglyEmphasized) { attributes[.font] = NSFont.systemFont(ofSize: readingSize, weight: .semibold) }
            if intent.contains(.emphasized) {
                attributes[.font] = NSFontManager.shared.convert(attributes[.font] as! NSFont, toHaveTrait: .italicFontMask)
            }
            if intent.contains(.code) { attributes[.font] = NSFont.monospacedSystemFont(ofSize: readingSize - 1, weight: .regular) }
            if let link = run.link { attributes[.link] = link }
            result.append(NSAttributedString(string: String(styled[run.range].characters), attributes: attributes))
        }
        return result
    }
}
