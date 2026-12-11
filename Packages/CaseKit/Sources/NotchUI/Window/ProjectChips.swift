import SwiftUI

// The Notes page's project filter: "All" and one chip per project. Double-click a chip to rename it in place;
// right-click it to rename or delete it.
struct ProjectChips: View {
    var projects: [String]
    @Binding var selected: String?
    @Binding var renaming: String?
    @Binding var draft: String
    var onRename: (_ name: String, _ newName: String) -> Void
    var onDelete: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ChipRows(spacing: 8) {
                ProjectChip(title: "All", isOn: selected == nil) { selected = nil }
                ForEach(projects, id: \.self) { name in
                    if renaming == name {
                        RenamingChip(text: $draft) { finishRenaming(name, $0) }
                    } else {
                        ProjectChip(title: name, isOn: selected == name) { selected = name } onDoubleClick: { startRenaming(name) }
                            .contextMenu {
                                Button("Rename…") { startRenaming(name) }
                                Button("Delete project") { onDelete(name) }
                            }
                    }
                }
            }
            if let name = renaming { RenameHint(outcome: outcome(renaming: name)) }
        }
    }

    private func startRenaming(_ name: String) {
        draft = name
        renaming = name
    }

    private func finishRenaming(_ name: String, _ ending: RenamingChip.Ending) {
        renaming = nil
        let outcome = outcome(renaming: name)
        if outcome.saves(ending) { onRename(name, draft) }
    }

    private func outcome(renaming name: String) -> ProjectRename {
        ProjectRename.outcome(of: name, to: draft, others: projects.filter { $0 != name })
    }
}

// What renaming a project to the typed name would do.
enum ProjectRename: Equatable {
    case unchanged, rename(String), merge(into: String)

    static func outcome(of name: String, to text: String, others: [String]) -> ProjectRename {
        let words = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        let newName = String(words.prefix(longest)).trimmingCharacters(in: .whitespaces)
        guard !newName.isEmpty, newName != name else { return .unchanged }
        if let other = others.first(where: { $0.caseInsensitiveCompare(newName) == .orderedSame }) { return .merge(into: other) }
        return .rename(newName)
    }

    // Return saves any change. Clicking away saves a plain rename but never merges, since that's harder to take back.
    func saves(_ ending: RenamingChip.Ending) -> Bool {
        switch (ending, self) {
        case (.cancelled, _), (_, .unchanged): false
        case (.submitted, _): true
        case (.leftField, .rename): true
        case (.leftField, .merge): false
        }
    }

    private static let longest = 40
}

private let chipShape = RoundedRectangle(cornerRadius: 15, style: .circular)

private struct ProjectChip: View {
    var title: String
    var isOn: Bool
    var action: () -> Void
    var onDoubleClick: (() -> Void)?
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 13, weight: isOn ? .semibold : .regular))
                .foregroundStyle(isOn ? Theme.onAccent : hovered ? Theme.ink : Theme.muted)
                .lineLimit(1)
                .padding(.horizontal, 13)
                .frame(height: 30)
                .background(isOn ? Theme.accent : Color.white.opacity(hovered ? 0.11 : 0.07), in: chipShape)
                .contentShape(chipShape)
        }
        .buttonStyle(.borderless)
        .simultaneousGesture(TapGesture(count: 2).onEnded { onDoubleClick?() })
        .onHover { hovered = $0 }
        .help(onDoubleClick == nil ? "Show all notes" : "Double-click to rename")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

struct RenamingChip: View {
    enum Ending { case submitted, leftField, cancelled }

    @Binding var text: String
    var onEnd: (Ending) -> Void
    @FocusState private var focused: Bool
    @State private var ended = false

    private static let font = Font.system(size: 13, weight: .semibold)

    var body: some View {
        // The hidden copy of the text sizes the chip to what's typed.
        Text(text.isEmpty ? "Project name" : text)
            .font(Self.font)
            .lineLimit(1)
            .hidden()
            .overlay {
                TextField("", text: $text, prompt: Text("Project name").foregroundStyle(Theme.faint))
                    .textFieldStyle(.plain)
                    .font(Self.font)
                    .foregroundStyle(Theme.ink)
                    .focused($focused)
                    .onSubmit { end(.submitted) }
                    .onExitCommand { end(.cancelled) }
                    .onChange(of: focused) { _, isFocused in if !isFocused { end(.leftField) } }
            }
            .padding(.horizontal, 13)
            .frame(minWidth: 60)
            .frame(height: 30)
            .background(Color.white.opacity(0.07), in: chipShape)
            .overlay(chipShape.strokeBorder(Theme.accent, lineWidth: 1.5))
            .onAppear { focused = true }
    }

    private func end(_ ending: Ending) {
        guard !ended else { return }
        ended = true
        onEnd(ending)
    }
}

private struct RenameHint: View {
    var outcome: ProjectRename

    var body: some View {
        Group {
            if case .merge(let other) = outcome {
                Text("\(other) is already a project. Return merges them, Esc cancels.").foregroundStyle(Theme.accent)
            } else {
                Text("Return to rename, Esc to cancel").foregroundStyle(Theme.faint)
            }
        }
        .font(WindowStyle.small)
    }
}
