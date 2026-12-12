import Brain
import CaseCore
import Foundation
import Notes

enum ProjectTools {
    static let mostMoved = 200

    static func all(notes: NotesStore) -> [Tool] {
        [create(notes), rename(notes), delete(notes), move(notes)]
    }

    static func advice(_ error: ProjectError) -> String {
        switch error {
        case .noName: error.localizedDescription
        case .unknown: error.localizedDescription + " Use one of these names exactly, or projects_create first if the user is starting a new project."
        }
    }

    // MARK: Tools

    private static func create(_ notes: NotesStore) -> Tool {
        Tool(
            name: "projects_create",
            description: "Makes a new project for the user's notes, when they start one. Not for a project already in the list "
                + "under another spelling or a longer name: use that one.",
            schema: Toolbox.schema(["name": ["type": "string", "description": "Short, as the user calls it, like \"CartBook\"."]])
        ) { input in
            await reply {
                let made = try await notes.createProject(input["name"]?.string ?? "")
                return made.isNew ? "Made the project \(made.name)." : "\(made.name) is already a project, so nothing changed."
            }
        }
    }

    private static func rename(_ notes: NotesStore) -> Tool {
        Tool(
            name: "projects_rename",
            description: "Renames a project and every note in it. Renaming it to another project's name merges the two, like when "
                + "the user says two projects are the same. Notes keep their dates and to-dos.",
            schema: Toolbox.schema(["name": ["type": "string", "description": "The project's name now."], "to": ["type": "string"]])
        ) { input in
            await reply {
                let renamed = try await notes.renameProject(input["name"]?.string ?? "", to: input["to"]?.string ?? "")
                return renamed.merged
                    ? "Merged into \(renamed.name); \(count(renamed.moved)) moved."
                    : "Renamed to \(renamed.name); \(count(renamed.moved)) changed."
            }
        }
    }

    private static func delete(_ notes: NotesStore) -> Tool {
        Tool(
            name: "projects_delete",
            description: "Deletes a project the user doesn't want any more; its notes stay, with no project. To combine two "
                + "projects, use projects_rename instead.",
            schema: Toolbox.schema(["name": ["type": "string"]])
        ) { input in
            await reply {
                let deleted = try await notes.deleteProject(input["name"]?.string ?? "")
                let left = switch deleted.unlinked {
                case 0: "It had no notes."
                case 1: "Its 1 note stays, with no project."
                default: "Its \(deleted.unlinked) notes stay, with no project."
                }
                return "Deleted the project \(deleted.name). " + left
            }
        }
    }

    private static func move(_ notes: NotesStore) -> Tool {
        Tool(
            name: "notes_move",
            description: "Puts notes in a project by their ids, or takes them out of any project. They keep their text, dates and "
                + "to-dos. Use it instead of saving a note again.",
            schema: Toolbox.schema([
                "ids": ["type": "array", "items": ["type": "string"]],
                "project": ["type": "string", "description": "A name exactly as in the projects list, or empty for no project."],
            ])
        ) { input in
            let ids = noteIDs(input["ids"])
            guard !ids.isEmpty else { return .error("Give the ids of the notes to move.") }
            guard ids.count <= mostMoved else { return .error("That's more than \(mostMoved) notes. To move a whole project, use projects_rename.") }
            return await reply(failing: "Nothing was moved. ") {
                let done = try await notes.move(ids, to: input["project"]?.string)
                guard !done.moved.isEmpty else { throw ToolError("No note has those ids. Find them with notes_search or notes_day.") }
                var text = done.project.map { "Moved \(count(done.moved.count)) to \($0)." } ?? "Took \(count(done.moved.count)) out of their project."
                if !done.missing.isEmpty { text += " No note has the id " + done.missing.map { "[\($0)]" }.joined(separator: ", ") + "." }
                return text
            }
        }
    }

    // MARK: Helpers

    // Notes show their ids in brackets, like [a1b2c3d4], so the brackets are taken off.
    static func noteIDs(_ input: JSON?) -> [String] {
        (input?.array ?? []).compactMap(\.string)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "[] ")) }
            .filter { !$0.isEmpty }
    }

    static func count(_ notes: Int) -> String {
        notes == 1 ? "1 note" : "\(notes) notes"
    }

    private static func reply(failing prefix: String = "", _ work: () async throws -> String) async -> Tool.Result {
        do {
            return Tool.Result(try await work())
        } catch let error as ProjectError {
            return .error(prefix + advice(error))
        } catch {
            return .error(error.localizedDescription)
        }
    }
}
