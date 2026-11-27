import AppKit
import PDFKit
import Safety
import UniformTypeIdentifiers

/// Opening files in their app and pulling text out of them on the Mac.
public enum Files {
    public enum ReadError: LocalizedError {
        case folder, tooBig, unsupported(String), empty

        public var errorDescription: String? {
            switch self {
            case .folder: "That's a folder. Search inside it with find_files instead."
            case .tooBig: "That file is too big to read (over 50 MB)."
            case .unsupported(let kind): "Case can't read text from \(kind.lowercased()) yet. It can open it for the user."
            case .empty: "That file has no text Case can read. It may be a scan or a picture."
            }
        }
    }

    public struct Download: Sendable, Equatable {
        public var date: Date
        public var site: String?
    }

    private static let largestReadable = 50_000_000

    public static func openVerdict(for url: URL) -> OpenPolicy.Verdict {
        let values = try? url.resourceValues(forKeys: [.contentTypeKey, .isDirectoryKey, .isPackageKey, .isExecutableKey, .isRegularFileKey])
        return OpenPolicy.check(
            type: values?.contentType,
            isFolder: values?.isDirectory == true,
            isPackage: values?.isPackage == true,
            isExecutable: values?.isRegularFile == true && values?.isExecutable == true
        )
    }

    /// When the file came from the internet in the last day, and from which site.
    public static func recentDownload(_ url: URL, within interval: TimeInterval = 24 * 60 * 60) -> Download? {
        guard let properties = try? url.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties,
              let date = properties[kLSQuarantineTimeStampKey as String] as? Date,
              Date.now.timeIntervalSince(date) < interval else { return nil }
        let source = (properties[kLSQuarantineOriginURLKey as String] ?? properties[kLSQuarantineDataURLKey as String]) as? URL
        return Download(date: date, site: source?.host())
    }

    public static func open(_ url: URL) async throws {
        try await NSWorkspace.shared.open(url, configuration: NSWorkspace.OpenConfiguration())
    }

    /// The file's text, read on this Mac: PDFs, plain text and code, Word, RTF and OpenDocument files.
    @concurrent
    public static func text(of url: URL) async throws -> String {
        let values = try url.resourceValues(forKeys: [.contentTypeKey, .isDirectoryKey, .isPackageKey, .fileSizeKey, .localizedTypeDescriptionKey])
        if values.isDirectory == true, values.isPackage != true { throw ReadError.folder }
        if values.fileSize ?? 0 > largestReadable { throw ReadError.tooBig }
        // PDFKit fails silently when macOS hasn't given Case the folder, so check first.
        guard FileManager.default.isReadableFile(atPath: url.path) else { throw CocoaError(.fileReadNoPermission) }
        let type = values.contentType ?? .data

        let text: String
        if type.conforms(to: .pdf) {
            text = PDFDocument(url: url)?.string ?? ""
        } else if type.conforms(to: .text), !type.conforms(to: .rtf) {
            var encoding = String.Encoding.utf8
            text = try String(contentsOf: url, usedEncoding: &encoding)
        } else if documentTypes.contains(where: type.conforms) {
            text = try NSAttributedString(url: url, options: [:], documentAttributes: nil).string
        } else {
            throw ReadError.unsupported(values.localizedTypeDescription ?? "that kind of file")
        }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ReadError.empty }
        return trimmed
    }

    /// What `NSAttributedString` reads besides plain text.
    private static let documentTypes: [UTType] = [
        .rtf, .rtfd, .flatRTFD,
        UTType("com.microsoft.word.doc"), UTType("org.openxmlformats.wordprocessingml.document"),
        UTType("org.oasis-open.opendocument.text"),
    ].compactMap(\.self)
}
