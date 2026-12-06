import SwiftUI

struct NoticeView: View {
    var notice: Notice
    var onUndo: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            StatusDot(color: notice.style == .removed ? Theme.muted : Theme.accent, pulsing: false)
            VStack(alignment: .leading, spacing: 3) {
                title.font(Theme.title).foregroundStyle(Theme.ink).lineLimit(2).truncationMode(.tail)
                if !notice.detail.isEmpty {
                    Text(notice.detail).font(Theme.detail).foregroundStyle(Theme.muted).lineLimit(4)
                }
            }
            Spacer(minLength: 8)
            if notice.style == .saved { Button("Undo", action: onUndo).buttonStyle(.ghost) }
            if let picture = notice.picture { Thumbnail(picture: picture).alignmentGuide(.firstTextBaseline) { $0.height / 2 + 4 } }
        }
    }

    private var title: Text {
        switch notice.style {
        case .saved: Text("\(Text("From Downloads:").foregroundStyle(Theme.accent)) \(notice.title)")
        case .copied: Text("\(Text("Screenshot").foregroundStyle(Theme.accent)) \(notice.title)")
        case .removed, .problem: Text(notice.title)
        }
    }
}

private struct Thumbnail: View {
    var picture: NSImage

    var body: some View {
        Image(nsImage: picture)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: 64, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.line))
    }
}

struct ReminderView: View {
    var card: ReminderCard
    var onSnooze: () -> Void
    var onDone: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                StatusDot(color: Theme.accent, pulsing: false)
                VStack(alignment: .leading, spacing: 3) {
                    Text(card.title).font(Theme.title).foregroundStyle(Theme.ink).lineLimit(3)
                    Text(card.detail).font(Theme.detail).foregroundStyle(Theme.muted).lineLimit(4)
                }
            }
            HStack(spacing: 8) {
                Spacer()
                Button("Snooze 10 min", action: onSnooze).buttonStyle(.ghost)
                Button("Done", action: onDone).buttonStyle(.primary)
            }
        }
    }
}

