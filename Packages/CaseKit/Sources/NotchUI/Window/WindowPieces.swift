import AppKit
import CaseCore
import SwiftUI

private struct FadeAboveBox: ViewModifier {
    @State private var below: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: CGFloat.self) { scroll in
                let past = scroll.contentSize.height - scroll.contentOffset.y - scroll.containerSize.height
                return past > 1 ? min(past / WindowStyle.chatFade, 1) : 0
            } action: { _, past in below = past }
            .edgeFade(EdgeFade.Edges(bottom: below), length: WindowStyle.chatFade)
    }
}

extension View {
    func fadesAboveBox() -> some View { modifier(FadeAboveBox()) }
}

struct ChatBox: View {
    @Binding var text: String
    var placeholder: String
    var hint: String
    var sendHelp: String
    var isDisabled = false
    var isWorking = false
    var showsTalk = false
    var onStop: (() -> Void)?
    var onSend: () -> Void
    @FocusState private var focused: Bool

    private var canSend: Bool { !isWorking && !isDisabled && !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var stops: Bool { isWorking && onStop != nil }

    var body: some View {
        VStack(spacing: 9) {
            VStack(alignment: .leading, spacing: 6) {
                TextField(placeholder, text: $text, axis: .vertical)
                    .disabled(isDisabled || (isWorking && onStop == nil))
                    .textFieldStyle(.plain)
                    .font(.system(size: 15))
                    .tracking(Theme.readingTracking)
                    .foregroundStyle(Theme.ink)
                    .lineLimit(2...8)
                    .focused($focused)
                    .onSubmit { if canSend { onSend() } }
                    .onKeyPress(.return, phases: .down) { press in
                        guard press.modifiers.contains(.shift) else { return .ignored }
                        NSApp.sendAction(#selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)), to: nil, from: nil)
                        return .handled
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 15)

                HStack(spacing: 8) {
                    Spacer()
                    if showsTalk {
                        HStack(spacing: 6) {
                            Image(systemName: "waveform").font(.system(size: 11, weight: .medium))
                            Text("Hold")
                            Kbd("⌥⌘")
                            Text("to talk")
                        }
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.faint)
                        .padding(.trailing, 4)
                    }
                    Button { stops ? onStop?() : onSend() } label: {
                        Image(systemName: stops ? "stop.fill" : "arrow.up")
                            .font(.system(size: stops ? 10 : 13, weight: .bold))
                            .foregroundStyle(Theme.onAccent)
                            .frame(width: 30, height: 30)
                            .background(Theme.accent.opacity(stops || canSend ? 1 : 0.35), in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(!stops && !canSend)
                    .help(stops ? "Stop (Esc)" : sendHelp)
                    .accessibilityLabel(stops ? "Stop" : "Send")
                    .background {
                        if stops {
                            Button("Stop") { onStop?() }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 10)
            }
            .background(WindowStyle.composer, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.line))
            .overlay(alignment: .top) {
                LinearGradient(colors: [.clear, Theme.accent.opacity(focused ? 0.9 : 0.35), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(height: 1)
                    .padding(.horizontal, 60)
            }
            .background {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(Theme.accent.opacity(focused ? 0.07 : 0.03))
                    .blur(radius: 18)
                    .offset(y: -6)
            }
            .contentShape(Rectangle())
            .onTapGesture { focused = true }
            Text(hint)
                .font(Theme.detail)
                .foregroundStyle(Theme.faint)
                .lineLimit(1)
        }
        .frame(maxWidth: WindowStyle.column)
        .onAppear { focused = true }
    }
}

struct PageHeader<Trailing: View>: View {
    var title: String
    var detail: String
    var back: (label: String, action: () -> Void)?
    @ViewBuilder var trailing: Trailing

    init(title: String, detail: String, back: (label: String, action: () -> Void)? = nil, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.detail = detail
        self.back = back
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(WindowStyle.pageTitle).foregroundStyle(Theme.ink).lineLimit(1)
                Text(detail).font(WindowStyle.label).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 16)
            trailing
        }
        .frame(maxWidth: WindowStyle.column + 40)
        .frame(height: WindowStyle.headerHeight, alignment: .bottom)
        .overlay(alignment: .topLeading) {
            if let back {
                Button(action: back.action) {
                    HStack(spacing: 5) {
                        Image(systemName: "chevron.left").font(.system(size: 10, weight: .semibold))
                        Text(back.label)
                    }
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(Theme.muted)
                    .frame(height: 24)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.top, 22)
                .keyboardShortcut(.cancelAction)
                .background(Button("", action: back.action).keyboardShortcut("[", modifiers: .command).hidden())
                .help("Back to \(back.label.lowercased()) (Esc)")
            }
        }
        .padding(.horizontal, 48)
        .padding(.bottom, 20)
        .frame(maxWidth: .infinity)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.line.opacity(0.6)).frame(height: 1) }
    }
}

struct LinkText: View {
    var title: String
    var color = Theme.muted
    var hoverColor: Color?
    var action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .foregroundStyle(hovered ? hoverColor ?? color : color.opacity(0.85))
                .underline(hovered, color: color.opacity(0.5))
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 }
    }
}

struct SearchField: View {
    var prompt: String
    @Binding var text: String
    var width: CGFloat = 220

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.faint)
            TextField("", text: $text, prompt: Text(prompt).foregroundStyle(Theme.faint))
                .textFieldStyle(.plain)
                .font(WindowStyle.label)
                .foregroundStyle(Theme.ink)
                .onExitCommand { text = "" }
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 11)).foregroundStyle(Theme.faint)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 12)
        .frame(width: width, height: 30)
        .background(WindowStyle.card, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

struct RemovedLine: View {
    var text: String
    var onUndo: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(text).foregroundStyle(Theme.faint)
            LinkText(title: "Undo", color: Theme.accent, action: onUndo)
            Spacer()
        }
        .font(.system(size: 13))
        .padding(.vertical, 9)
        .transition(.opacity)
    }
}

struct Separator: View {
    var body: some View { Rectangle().fill(Theme.line.opacity(0.6)).frame(height: 1) }
}

struct SectionTitle: View {
    var title: String
    var detail: String?

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(Theme.ink)
            if let detail { Text(detail).font(.system(size: 13)).foregroundStyle(Theme.faint) }
        }
    }
}

struct TabLabel: View {
    var title: String
    var isOn: Bool

    var body: some View {
        Text(title)
            .font(.system(size: 13, weight: isOn ? .semibold : .regular))
            .foregroundStyle(isOn ? Theme.ink : Theme.muted)
            .lineLimit(1)
            .padding(.bottom, 9)
            .overlay(alignment: .bottom) {
                if isOn { Rectangle().fill(Theme.accent).frame(height: 1.5) }
            }
            .contentShape(Rectangle())
    }
}

extension View {
    func tabsLine() -> some View {
        overlay(alignment: .bottom) { Separator() }
    }
}

struct SearchWords {
    let words: [String]

    init(_ search: String) {
        words = Self.folded(search).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    var isEmpty: Bool { words.isEmpty }

    func match(_ fields: [String?]) -> Bool {
        let text = Self.folded(fields.compactMap(\.self).joined(separator: " "))
        return words.allSatisfy(text.contains)
    }

    private static func folded(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }
}

struct ChipRows: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let places = arrange(subviews, in: proposal.width ?? .infinity)
        return CGSize(width: places.map(\.maxX).max() ?? 0, height: places.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, place) in zip(subviews, arrange(subviews, in: bounds.width)) {
            subview.place(at: CGPoint(x: bounds.minX + place.minX, y: bounds.minY + place.minY), proposal: ProposedViewSize(place.size))
        }
    }

    private func arrange(_ subviews: Subviews, in width: CGFloat) -> [CGRect] {
        var places: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            places.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return places
    }
}
