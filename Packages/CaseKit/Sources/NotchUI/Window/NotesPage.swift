import AppKit
import CaseCore
import SwiftUI

struct NotesPage: View {
    @Bindable var window: WindowModel
    @State private var search = ""
    @State private var renaming: String?
    @State private var draft = ""

    init(window: WindowModel, renaming: String? = nil, draft: String? = nil) {
        self.window = window
        _renaming = State(initialValue: renaming)
        _draft = State(initialValue: draft ?? renaming ?? "")
    }

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(title: "Notes", detail: "What you told Case and saved, day by day") {
                SearchField(prompt: "Search notes", text: $search)
            }
            let days = shown
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    let projects = window.shownProjects.map(\.name)
                    if !projects.isEmpty {
                        ProjectChips(projects: projects, selected: $window.notesProject, renaming: $renaming, draft: $draft,
                                     onRename: window.onRenameProject, onDelete: window.deleteProject)
                    }
                    ForEach(window.projects.filter { window.removing[.project($0.name)] != nil }) { project in
                        RemovedLine(text: "Deleted \(project.name). " + (project.notes == 0 ? "It had no notes." : "Its notes stay.")) {
                            window.undo(.project(project.name))
                        }
                    }
                    if days.isEmpty {
                        Text(empty)
                            .font(WindowStyle.label)
                            .foregroundStyle(Theme.muted)
                            .frame(maxWidth: .infinity)
                            .padding(.top, 80)
                    }
                    ForEach(days) { day in
                        if day.id != days.first?.id { Separator() }
                        NoteDaySection(day: day, showsProject: window.notesProject == nil) { id in
                            window.focusedReminder = id
                            window.page = .reminders
                        }
                    }
                }
                .frame(maxWidth: WindowStyle.column + 40, alignment: .leading)
                .padding(.horizontal, 48)
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var empty: String {
        if !search.trimmingCharacters(in: .whitespaces).isEmpty { return "No notes match “\(search)”." }
        if let name = window.notesProject {
            return window.projects.first { $0.name == name }?.notes == 0 ? "No notes in \(name) yet." : "Nothing here in the last 90 days."
        }
        return "Nothing saved yet. Case keeps notes on what you tell it as you talk, and pages you ask it to save."
    }

    private var shown: [NoteDay] { Self.matching(Self.filtered(window.notes, window.notesProject), search) }

    static func filtered(_ notes: [NoteDay], _ project: String?) -> [NoteDay] {
        guard let project else { return notes }
        return notes.compactMap { day in
            var day = day
            day.notes = day.notes.filter { $0.project == project }
            return day.notes.isEmpty ? nil : day
        }
    }

    static func matching(_ notes: [NoteDay], _ search: String) -> [NoteDay] {
        let words = SearchWords(search)
        guard !words.isEmpty else { return notes }
        return notes.compactMap { day in
            var day = day
            day.notes = day.notes.filter { words.match([$0.text, $0.project, $0.site, $0.file]) }
            return day.notes.isEmpty ? nil : day
        }
    }
}

private struct NoteDaySection: View {
    var day: NoteDay
    var showsProject: Bool
    var onOpenReminder: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            SectionTitle(title: day.title, detail: day.title == day.date ? nil : day.date)
                .padding(.bottom, 4)
            ForEach(day.notes) { NoteRowView(note: $0, showsProject: showsProject, onOpenReminder: onOpenReminder) }
        }
    }
}

private struct NoteRowView: View {
    var note: NoteRow
    var showsProject: Bool
    var onOpenReminder: (String) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(note.text)
                .font(.system(size: 14))
                .foregroundStyle(Theme.readingInk)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            HStack(spacing: 0) {
                Text(note.time)
                if note.isLearned {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10))
                        .padding(.leading, 5)
                        .help("Case learned this from a chat")
                        .accessibilityLabel("Learned by Case")
                }
                if showsProject, let project = note.project { dot; Text(project) }
                if let link = note.link, let site = note.site {
                    dot
                    LinkText(title: site + " ↗") { NSWorkspace.shared.open(link) }
                        .help(link.absoluteString)
                }
                if let file = note.file { dot; Text(file).lineLimit(1) }
                if let reminder = note.reminder {
                    dot
                    LinkText(title: "Reminder ↗", color: Theme.accent) { onOpenReminder(reminder) }
                        .help("Show it in Reminders")
                }
            }
            .font(.system(size: 12))
            .foregroundStyle(Theme.faint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 10)
    }

    private var dot: some View { Text("  ·  ") }
}
