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

private struct Thumbnail: View {
    var picture: NSImage
    var isVideo: Bool

    var body: some View {
        Image(nsImage: picture)
            .resizable()
            .aspectRatio(contentMode: .fill)
            .frame(width: 64, height: 40)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.line))
            .overlay { if isVideo { playMark } }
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

