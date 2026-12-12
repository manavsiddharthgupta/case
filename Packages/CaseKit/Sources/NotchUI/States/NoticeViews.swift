import SwiftUI

struct NoticeView: View {
    var notice: Notice

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            StatusDot(color: Theme.accent, pulsing: false)
            VStack(alignment: .leading, spacing: 3) {
                title.font(Theme.title).foregroundStyle(Theme.ink).lineLimit(2).truncationMode(.tail)
                if !notice.detail.isEmpty {
                    Text(notice.detail).font(Theme.detail).foregroundStyle(Theme.muted).lineLimit(4)
                }
            }
            Spacer(minLength: 8)
            if let picture = notice.picture {
                Thumbnail(picture: picture, isVideo: notice.style == .recorded).alignmentGuide(.firstTextBaseline) { $0.height / 2 + 4 }
            }
        }
    }

    private var title: Text {
        switch notice.style {
        case .copied: Text("\(Text("Screenshot").foregroundStyle(Theme.accent)) \(notice.title)")
        case .recorded: Text("\(Text("Recording").foregroundStyle(Theme.accent)) \(notice.title)")
        }
    }
}

// The whole picture, never cropped: it keeps its own shape inside the box, framed by a border just outside it so the
// border shows on light and dark pictures alike.
private struct Thumbnail: View {
    var picture: NSImage
    var isVideo: Bool

    private static let box = CGSize(width: 76, height: 48)
    private static let gap: CGFloat = 2

    var body: some View {
        Image(nsImage: picture)
            .resizable()
            .aspectRatio(contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 3, style: .continuous))
            .overlay { if isVideo { playMark } }
            .padding(Self.gap)
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Theme.muted.opacity(0.7), lineWidth: 1))
            .frame(maxWidth: Self.box.width, maxHeight: Self.box.height)
    }

    private var playMark: some View {
        Image(systemName: "play.fill")
            .font(.system(size: 9))
            .foregroundStyle(.white)
            .offset(x: 0.5)
            .frame(width: 22, height: 22)
            .background(.black.opacity(0.7), in: .circle)
    }
}

