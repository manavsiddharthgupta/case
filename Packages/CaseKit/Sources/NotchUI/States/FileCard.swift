import AppKit
import SwiftUI

struct FileMentions {
    var text: String
    var files: [FileRef] = []

    init(_ answer: String, lookUp: (String) -> FileLookup) {
        var kept: [String] = []
        for line in answer.components(separatedBy: "\n") {
            guard let found = Self.onlyFiles(line, lookUp: lookUp) else {
                kept.append(line)
                continue
            }
            for file in found where !files.contains(file) { files.append(file) }
        }
        let answer = kept.joined(separator: "\n")
        var text = "", cursor = answer.startIndex
        for match in answer.matches(of: /`([^`\n]+)`/) {
            text += answer[cursor..<match.range.lowerBound]
            switch lookUp(String(match.output.1)) {
            case .found(let file):
                text += Self.escaped(Self.short(file.url.lastPathComponent))
                if !files.contains(file) { files.append(file) }
            case .missing(let name):
                text += Self.escaped(Self.short(name))
            case .notAFile:
                text += answer[match.range]
            }
            cursor = match.range.upperBound
        }
        self.text = text + answer[cursor...]
    }

    static func onlyFiles(_ line: String, lookUp: (String) -> FileLookup) -> [FileRef]? {
        guard let match = line.wholeMatch(of: /\s*(?:[-*•]\s+)?(?:\w+(?:\s\w+)?:\s*)?((?:`[^`\n]+`[\s,;]*(?:and\s+)?)+)\.?\s*/) else {
            return nil
        }
        var found: [FileRef] = []
        for path in match.output.1.matches(of: /`([^`\n]+)`/) {
            guard case .found(let file) = lookUp(String(path.output.1)) else { return nil }
            found.append(file)
        }
        return found.isEmpty ? nil : found
    }

    static func short(_ name: String, longest: Int = 36) -> String {
        guard name.count > longest else { return name }
        let tail = longest / 3
        return String(name.prefix(longest - tail - 1)) + "\u{2060}…\u{2060}" + String(name.suffix(tail))
    }

    private static func escaped(_ name: String) -> String {
        name.reduce(into: "") { result, character in
            if "\\`*_[]".contains(character) { result.append("\\") }
            result.append(character)
        }
    }
}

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
