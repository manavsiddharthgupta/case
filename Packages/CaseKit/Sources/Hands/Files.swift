import AppKit
import PDFKit
import Safety
import UniformTypeIdentifiers
import Vision

/// Opening files in their app and pulling text out of them on the Mac.
public enum Files {
    public enum ReadError: LocalizedError {
        case folder, tooBig, unsupported(String), empty, locked

        public var errorDescription: String? {
            switch self {
            case .folder: "That's a folder. Search inside it with find_files instead."
            case .tooBig: "That file is too big to read (over 50 MB)."
            case .unsupported(let kind): "Case can't read text from \(kind.lowercased()) yet. It can open it for the user."
            case .empty: "That file has no text Case can read."
            case .locked: "That PDF is locked with a password, so Case can't read it."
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

    /// The file's text, read on this Mac: PDFs, plain text and code, emails, Word, RTF and OpenDocument files,
    /// and the words in pictures and scans. `pages` stops a long PDF early.
    @concurrent
    public static func text(of url: URL, pages: Int = .max) async throws -> String {
        let values = try url.resourceValues(forKeys: [.contentTypeKey, .isDirectoryKey, .isPackageKey, .fileSizeKey, .localizedTypeDescriptionKey])
        if values.isDirectory == true, values.isPackage != true { throw ReadError.folder }
        if values.fileSize ?? 0 > largestReadable { throw ReadError.tooBig }
        // PDFKit fails silently when macOS hasn't given Case the folder, so check first.
        guard FileManager.default.isReadableFile(atPath: url.path) else { throw CocoaError(.fileReadNoPermission) }
        let type = values.contentType ?? .data

        let text: String
        if type.conforms(to: .pdf) {
            text = try await pdfText(url, pages: pages)
        } else if type.conforms(to: .image) {
            text = try await recognizedText(in: NSImage(contentsOf: url))
        } else if type.conforms(to: .text) && !type.conforms(to: .rtf) || type.conforms(to: .emailMessage) {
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

    /// A scanned PDF has no text of its own, so its pages are read like pictures.
    private static func pdfText(_ url: URL, pages limit: Int) async throws -> String {
        guard let pdf = PDFDocument(url: url) else { return "" }
        if pdf.isLocked { throw ReadError.locked }
        let pages = (0 ..< min(pdf.pageCount, limit)).compactMap(pdf.page)
        let text = pages.compactMap(\.string).joined(separator: "\n")
        guard text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return text }
        var scanned: [String] = []
        for page in pages {
            let bounds = page.bounds(for: .mediaBox)
            let scale = 2000 / max(bounds.width, 1)
            scanned.append(try await recognizedText(in: page.thumbnail(of: CGSize(width: bounds.width * scale, height: bounds.height * scale), for: .mediaBox)))
        }
        return scanned.joined(separator: "\n")
    }

    /// Apple's on-device text recognition, line by line from the top.
    private static func recognizedText(in image: NSImage?) async throws -> String {
        guard let image = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return "" }
        var request = RecognizeTextRequest()
        request.recognitionLevel = .accurate
        let lines = try await request.perform(on: image)
        return lines.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    /// What `NSAttributedString` reads besides plain text.
    private static let documentTypes: [UTType] = [
        .rtf, .rtfd, .flatRTFD,
        UTType("com.microsoft.word.doc"), UTType("org.openxmlformats.wordprocessingml.document"),
        UTType("org.oasis-open.opendocument.text"),
    ].compactMap(\.self)
}
