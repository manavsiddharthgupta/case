import SwiftUI

/// The Darkroom look from the Case brand system: pure black fused to the notch, ink text,
/// and one amber safelight for what Case saved or is doing. Red is for live and destructive only.
enum Theme {
    static let surface = Color(hex: 0x000000)
    static let raised = Color(hex: 0x141414)
    static let line = Color(hex: 0x262626)
    static let muted = Color(hex: 0x8A8A86)
    static let faint = muted.opacity(0.65)
    static let ink = Color(hex: 0xF2F2F0)
    static let accent = Color(hex: 0xFFB547)
    static let onAccent = Color(hex: 0x1A1200)
    static let danger = Color(hex: 0xFF6B5E)

    static let title = Font.system(size: 13, weight: .medium)
    static let body = Font.system(size: 13)
    static let detail = Font.system(size: 11, design: .monospaced)
    /// An answer's words, read at a glance in the notch: a point larger than the rest, a touch of space between
    /// letters, and room between lines. Its white is a little softer than ink, since bright text on pure black
    /// looks heavier than it is.
    static let reading = Font.system(size: 14)
    static let readingStrong = Font.system(size: 14, weight: .semibold)
    static let readingTracking: CGFloat = 0.2
    static let readingLineSpacing: CGFloat = 4
    static let readingInk = Color(hex: 0xE6E6E2)
    /// The question above an answer: the answer's size, a step quieter, so the two read as asked and answered.
    static let questionInk = Color(hex: 0xADADA8)
    /// Between an answer's paragraphs, and between the items of a list.
    static let paragraphGap: CGFloat = 12
    static let itemGap: CGFloat = 5
    /// Mono XS: +4% tracking.
    static let detailTracking: CGFloat = 0.44

    static let width: CGFloat = 600
    static let padding: CGFloat = 16
    static let corner: CGFloat = 28
    static let restingCorner: CGFloat = 10
    static let dot: CGFloat = 7
    static let lineHeight: CGFloat = 18
    /// Room above what the notch shows, under the notch itself.
    static let contentTop: CGFloat = 4
    /// In a chat: between the question and its answer, and between the answer and the line below.
    static let questionGap: CGFloat = 8
    static let inputGap: CGFloat = 14

    /// The whole notch, a long answer and all, takes at most this share of the screen's height.
    static let tallestShare: CGFloat = 0.30

    /// How tall the answer grows before it scrolls: whatever that share of the screen leaves once the notch, the
    /// question, the line below and the spacing have theirs. Never under three lines, so a small screen or a long
    /// question still leaves some answer to read.
    static func longestAnswer(screenHeight: CGFloat, notchHeight: CGFloat, besides others: CGFloat) -> CGFloat {
        let spacing = contentTop + padding + questionGap + inputGap
        return max(3 * lineHeight, screenHeight * tallestShare - notchHeight - spacing - others)
    }

    static let motion = Animation.smooth(duration: 0.28)
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

/// Flat, never glowing; it may pulse while something is live or in progress.
struct StatusDot: View {
    var color: Color
    var pulsing = false

    var body: some View {
        Circle()
            .fill(color)
            .frame(width: Theme.dot, height: Theme.dot)
            .phaseAnimator([1, 0.35]) { dot, opacity in
                dot.opacity(pulsing ? opacity : 1)
            } animation: { _ in .easeInOut(duration: 0.8) }
    }
}

/// Primary is the one amber action in a panel; ghost is everything else; danger ends or removes something.
struct CaseButtonStyle: ButtonStyle {
    enum Kind {
        case primary, ghost, danger
    }

    var kind: Kind

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(foreground)
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(kind == .primary ? Theme.accent : .clear, in: Capsule())
            .overlay {
                if kind != .primary { Capsule().strokeBorder(kind == .danger ? Theme.danger : Theme.line) }
            }
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.7 : 1)
    }

    private var foreground: Color {
        switch kind {
        case .primary: Theme.onAccent
        case .ghost: Theme.ink
        case .danger: Theme.danger
        }
    }
}

extension ButtonStyle where Self == CaseButtonStyle {
    static var primary: CaseButtonStyle { CaseButtonStyle(kind: .primary) }
    static var ghost: CaseButtonStyle { CaseButtonStyle(kind: .ghost) }
    static var danger: CaseButtonStyle { CaseButtonStyle(kind: .danger) }
}

/// A key, drawn like the brand kit's `esc` and `⌘ Space`.
struct Kbd: View {
    var key: String

    init(_ key: String) {
        self.key = key
    }

    var body: some View {
        Text(key)
            .font(Theme.detail)
            .foregroundStyle(Theme.muted)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Theme.line))
    }
}

/// Five bars that rise with a voice: red while Case listens to the user, amber while a meeting records.
struct SoundBars: View {
    var level: Double
    var color: Color
    private let shape: [Double] = [0.5, 0.8, 1, 0.8, 0.5]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(shape.indices, id: \.self) { index in
                Capsule()
                    .fill(color)
                    .frame(width: 2.5, height: 3 + 11 * level * shape[index])
            }
        }
        .frame(height: 14)
        .animation(.easeOut(duration: 0.1), value: level)
    }
}
