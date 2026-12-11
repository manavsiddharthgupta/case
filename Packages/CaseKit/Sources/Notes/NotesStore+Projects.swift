import Foundation

extension NotesStore {
    // The busiest project first; projects with no notes come last, in the order they were made.
    public func projects() throws -> [Project] {
        try refresh()
        var projects: [Project] = []
        for (name, notes) in try index.projectCounts() {
            if let same = projects.firstIndex(where: { ProjectName.same($0.name, name) }) {
                projects[same].notes += notes
            } else {
                projects.append(Project(name: name, notes: notes))
            }
        }
        for name in book.names where !projects.contains(where: { ProjectName.same($0.name, name) }) {
            projects.append(Project(name: name, notes: 0))
        }
        return projects
    }

    // The project's name as it's kept, or nil when there's no such project.
    public func project(named name: String?) throws -> String? {
        guard let name = ProjectName.cleaned(name) else { return nil }
        return try projects().first { ProjectName.same($0.name, name) }?.name
    }

    // Like project(named:), but a name that isn't a project is an error, so a note is never filed under a new one.
    func knownProject(_ name: String?) throws -> String? {
        guard let name = ProjectName.cleaned(name) else { return nil }
        let known = try projects().map(\.name)
        guard let found = known.first(where: { ProjectName.same($0, name) }) else { throw ProjectError.unknown(name, known: known) }
        return found
    }

    public func createProject(_ name: String) throws -> ProjectCreated {
        guard let name = ProjectName.cleaned(name) else { throw ProjectError.noName }
        if let existing = try project(named: name) { return ProjectCreated(name: existing, isNew: false) }
        try book.add(name)
        return ProjectCreated(name: name, isNew: true)
    }

    // Renaming to another project's name merges the two.
    public func renameProject(_ name: String, to newName: String) throws -> ProjectRenamed {
        guard let wanted = ProjectName.cleaned(newName), let old = try knownProject(name) else { throw ProjectError.noName }
        let other = try projects().first { ProjectName.same($0.name, wanted) && !ProjectName.same($0.name, old) }?.name
        let renamed = other ?? wanted
        guard renamed != old else { return ProjectRenamed(name: old, merged: false, moved: 0) }
        let moved = try setProject(of: index.filesWithProject(old), to: renamed).count
        try book.rename(old, to: renamed)
        return ProjectRenamed(name: renamed, merged: other != nil, moved: moved)
    }

    // The project's notes stay, with no project.
    public func deleteProject(_ name: String) throws -> ProjectDeleted {
        guard let name = try knownProject(name) else { throw ProjectError.noName }
        let unlinked = try setProject(of: index.filesWithProject(name), to: nil).count
        try book.remove(name)
        return ProjectDeleted(name: name, unlinked: unlinked)
    }

    // A nil or blank project takes the notes out of any project.
    public func move(_ ids: [String], to project: String?) throws -> NotesMoved {
        let target = try knownProject(project)
        let idsByFile = try index.files(of: ids)
        let found = idsByFile.values.reduce(into: Set<String>()) { $0.formUnion($1) }
        let moved = try setProject(of: idsByFile, to: target)
        var missing: [String] = []
        for id in ids where !found.contains(id) && !missing.contains(id) { missing.append(id) }
        return NotesMoved(project: target, moved: moved, missing: missing)
    }

    private var book: ProjectBook { ProjectBook(url: folder.appending(path: "projects.json")) }

    // Rewrites each day's file once, changing only the project of the given notes.
    private func setProject(of idsByFile: [String: Set<String>], to project: String?) throws -> [Entry] {
        var changed: [Entry] = []
        for (file, ids) in idsByFile.sorted(by: { $0.key < $1.key }) {
            guard let day = Self.day(file), let text = read(file) else { continue }
            var lines = NoteLine.lines(of: text)
            let notes = NoteLine.numbered(lines, day: day, name: file, calendar: calendar).filter { ids.contains($0.entry.id) }
            guard !notes.isEmpty else { continue }
            for (line, note) in notes {
                var note = note
                note.project = project
                lines[line] = NoteLine.text(of: note, in: calendar)
                changed.append(note)
            }
            try write(lines.joined(separator: "\n"), to: file)
        }
        return changed
    }
}
