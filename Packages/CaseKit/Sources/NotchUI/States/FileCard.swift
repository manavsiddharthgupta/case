import AppKit
import SwiftUI

/// The files an answer mentions. Claude writes paths in backticks; in the text they become just the
/// file's name, and each file gets a card under the answer.
struct FileMentions {
    var text: String
    var files: [FileRef] = []

    init(_ answer: String, lookUp: (String) -> FileRef?) {
        var text = "", cursor = answer.startIndex
        for match in answer.matches(of: /`([^`\n]+)`/) {
            text += answer[cursor..<match.range.lowerBound]
            if let file = lookUp(String(match.output.1)) {
                text += Self.escaped(file.url.lastPathComponent)
                if !files.contains(file) { files.append(file) }
            } else {
                text += answer[match.range]
            }
            cursor = match.range.upperBound
        }
        self.text = text + answer[cursor...]
    }

    /// File names often have underscores, which markdown would turn into italics.
    private static func escaped(_ name: String) -> String {
        name.reduce(into: "") { result, character in
            if "\\`*_[]".contains(character) { result.append("\\") }
            result.append(character)
        }
    }
}

/// The quiet row under the first few file cards that shows the rest.
struct MoreFilesButton: View {
    var count: Int
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text("\(count) more \(count == 1 ? "file" : "files")")
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold))
            }
            .font(Theme.detail)
            .foregroundStyle(Theme.muted)
            .padding(.leading, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A file from an answer: its own icon, name and folder. Clicking opens it.
struct FileCard: View {
    var file: FileRef
    var onOpen: (URL) -> Void
    @State private var isHovered = false

    var body: some View {
        Button { onOpen(file.url) } label: {
            HStack(spacing: 10) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: file.url.path))
                    .resizable()
                    .frame(width: 26, height: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(file.url.lastPathComponent)
                        .font(Theme.body)
                        .foregroundStyle(Theme.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(file.folder)
                        .font(Theme.detail)
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                        .truncationMode(.head)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.up.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(isHovered ? Theme.ink : Theme.faint)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(isHovered ? Theme.line : Theme.raised, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.line))
            .contentShape(RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .animation(.easeOut(duration: 0.12), value: isHovered)
        .help("Open \(file.url.lastPathComponent)")
    }
}
