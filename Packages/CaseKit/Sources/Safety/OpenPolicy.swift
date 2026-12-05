import UniformTypeIdentifiers

public enum OpenPolicy {
    public enum Verdict: Equatable, Sendable {
        case open
        case refuse(String)
    }

    private static let refusedKinds: [UTType] = [.executable, .application, .bundle, .script, .internetLocation, .diskImage, .aliasFile]
    private static let refusedIdentifiers: Set = ["com.apple.installer-package-archive", "com.apple.mobileconfig"]
    private static let allowedKinds: [UTType] = [.text, .compositeContent, .image, .audiovisualContent, .archive, .emailMessage]

    public static func check(type: UTType?, isFolder: Bool = false, isPackage: Bool = false, isExecutable: Bool = false) -> Verdict {
        guard let type else { return .refuse("Case can't tell what kind of file that is, so it won't open it.") }
        let kind = type.localizedDescription ?? "that kind of file"
        if refusedKinds.contains(where: type.conforms) || refusedIdentifiers.contains(type.identifier) {
            return .refuse("That's \(kind.lowercased()). Case doesn't open files that run, install or redirect.")
        }
        if isFolder, !isPackage { return .open }
        if isExecutable { return .refuse("That file is set to run as a program, so Case won't open it.") }
        if allowedKinds.contains(where: type.conforms) { return .open }
        return .refuse("Case only opens documents, pictures, music, videos, archives and folders, not \(kind.lowercased()).")
    }
}
