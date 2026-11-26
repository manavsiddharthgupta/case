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
    /// Mono XS: +4% tracking.
    static let detailTracking: CGFloat = 0.44

    static let width: CGFloat = 420
    static let padding: CGFloat = 16
    static let corner: CGFloat = 28
    static let restingCorner: CGFloat = 10
    static let ear: CGFloat = 36
    static let dot: CGFloat = 7
    static let lineHeight: CGFloat = 18
    static let longestAnswer: CGFloat = 360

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

/// Where something came from or what Case did, like "Searching the web".
struct SourceTag: View {
    var text: String
    var color = Theme.muted

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 4, height: 4)
            Text(text)
                .font(Theme.detail)
                .tracking(Theme.detailTracking)
                .foregroundStyle(Theme.muted)
        }
    }
}

/// Lays views out in rows, wrapping to the next row when one is full.
struct FlowLayout: Layout {
    var spacing: CGFloat = 12
    var rowSpacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(width: proposal.width ?? .infinity, subviews: subviews)
        let height = rows.map(\.height).reduce(0, +) + rowSpacing * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: rows.map(\.width).max() ?? 0, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in rows(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for index in row.indices {
                let size = subviews[index].sizeThatFits(.unspecified)
                subviews[index].place(at: CGPoint(x: x, y: y), proposal: .unspecified)
                x += size.width + spacing
            }
            y += row.height + rowSpacing
        }
    }

    private func rows(width: CGFloat, subviews: Subviews) -> [(indices: [Int], width: CGFloat, height: CGFloat)] {
        var rows: [(indices: [Int], width: CGFloat, height: CGFloat)] = []
        for index in subviews.indices {
            let size = subviews[index].sizeThatFits(.unspecified)
            if let last = rows.last, last.width + spacing + size.width <= width {
                rows[rows.count - 1].indices.append(index)
                rows[rows.count - 1].width += spacing + size.width
                rows[rows.count - 1].height = max(last.height, size.height)
            } else {
                rows.append(([index], size.width, size.height))
            }
        }
        return rows
    }
}
