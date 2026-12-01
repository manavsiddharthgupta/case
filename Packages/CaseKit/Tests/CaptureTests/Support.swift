@testable import Capture
import CaseCore
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import Notes
import PDFKit
import UniformTypeIdentifiers

/// Made-up files, written the way they'd arrive: PDFs with text, scans with none, locked PDFs, pictures.
enum Sample {
    @discardableResult
    static func text(_ name: String, _ text: String, in folder: URL) throws -> URL {
        let url = folder.appending(path: name)
        try Data(text.utf8).write(to: url)
        return url
    }

    @discardableResult
    static func pdf(_ name: String, pages: [String], password: String? = nil, in folder: URL) throws -> URL {
        let url = folder.appending(path: name)
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let context = CGContext(url as CFURL, mediaBox: &box, nil)!
        for page in pages {
            context.beginPDFPage(nil)
            draw(page, in: context, height: box.height)
            context.endPDFPage()
        }
        context.closePDF()
        if let password {
            let document = PDFDocument(url: url)!
            document.write(to: url, withOptions: [.userPasswordOption: password, .ownerPasswordOption: password])
        }
        return url
    }

    /// A PDF whose page is only a picture of the text, like a phone scan.
    @discardableResult
    static func scannedPDF(_ name: String, _ text: String, in folder: URL) throws -> URL {
        let url = folder.appending(path: name)
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        let context = CGContext(url as CFURL, mediaBox: &box, nil)!
        context.beginPDFPage(nil)
        context.draw(picture(of: text, size: CGSize(width: 1224, height: 1584)), in: box)
        context.endPDFPage()
        context.closePDF()
        return url
    }

    @discardableResult
    static func png(_ name: String, _ text: String?, in folder: URL) throws -> URL {
        let url = folder.appending(path: name)
        let image = picture(of: text ?? "", size: CGSize(width: 1200, height: 800))
        let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        return url
    }

    private static func picture(of text: String, size: CGSize) -> CGImage {
        let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(origin: .zero, size: size))
        draw(text, in: context, height: size.height, fontSize: size.width / 30)
        return context.makeImage()!
    }

    private static func draw(_ text: String, in context: CGContext, height: CGFloat, fontSize: CGFloat = 16) {
        let font = CTFontCreateWithName("Helvetica" as CFString, fontSize, nil)
        for (number, line) in text.split(separator: "\n").enumerated() {
            let attributed = NSAttributedString(string: String(line), attributes: [.init(kCTFontAttributeName as String): font])
            context.textPosition = CGPoint(x: fontSize * 2, y: height - fontSize * 3 - CGFloat(number) * fontSize * 1.6)
            CTLineDraw(CTLineCreateWithAttributedString(attributed), context)
        }
    }
}

/// Stands in for Claude: answers by the file's name, can be slow or fail, and remembers what it was shown.
final class FakeClaude: @unchecked Sendable {
    private let lock = NSLock()
    private var _inputs: [String] = []
    private var running = 0
    private var _mostAtOnce = 0
    var delay = Duration.zero
    var failing = false

    var inputs: [String] { lock.withLock { _inputs } }
    var mostAtOnce: Int { lock.withLock { _mostAtOnce } }
    var calls: Int { inputs.count }

    func answer(_ instructions: String, _ input: String) async throws -> String {
        lock.withLock {
            _inputs.append(input)
            running += 1
            _mostAtOnce = max(_mostAtOnce, running)
        }
        defer { lock.withLock { running -= 1 } }
        if delay > .zero { try await Task.sleep(for: delay) }
        if lock.withLock({ failing }) { throw CocoaError(.featureUnsupported) }
        let name = input.split(separator: "\n").first?.lowercased() ?? ""
        if name.contains("garbled") { return "Sorry, I can't help with that." }
        if name.contains("flyer") { return #"{"save":"nothing"}"# }
        if name.contains("backwards statement") {
            return #"{"save":"note","title":"Statement","label":"Statement","line":"A statement.","from":"2026-10-31","to":"2026-08-01"}"#
        }
        if name.contains("statement") {
            return #"{"save":"note","title":"GPay statement, Aug–Oct 2026","label":"Statement","line":"Google Pay UPI statement for 1 Aug to 31 Oct 2026.","from":"2026-08-01","to":"2026-10-31"}"#
        }
        if ["salary", "passport", "bank", "insurance"].contains(where: input.lowercased().contains) {
            return #"{"save":"record","title":"Salary, November","label":"Salary","line":"November 2026 salary from Acme, ₹85,000 net.","kind":"income","happens":"2026-11-30","amount":85000,"currency":"INR","merchant":"Acme"}"#
        }
        if name.contains("invoice") || name.contains("bill") {
            return #"{"save":"record","title":"Airtel bill, due 3 Dec","label":"Bill","line":"Airtel broadband bill of ₹649 for November 2026, due 3 Dec 2026.","kind":"bill","happens":"2026-12-03","amount":649,"currency":"INR","merchant":"Airtel","category":"bills"}"#
        }
        if name.contains("ticket") {
            return "```json\n" + #"{"save":"record","title":"IndiGo BLR → DEL, 12 Dec","label":"Booking","line":"IndiGo flight 6E 2341 from Bengaluru to Delhi on 12 Dec 2026, PNR X7K2LM, ₹6,240.","kind":"booking","happens":"2026-12-12","amount":"₹6,240","currency":"INR","merchant":"IndiGo"}"# + "\n```"
        }
        if name.contains("paper") || name.contains("scan") || name.contains("photo") || name.contains("receipt") {
            return #"{"save":"note","title":"Paper \"Attention Is All You Need\"","label":"Paper","line":"Paper: \"Attention Is All You Need\" (Vaswani et al.), about transformers."}"#
        }
        return #"{"save":"nothing"}"#
    }
}

/// Everything a capture needs, in fresh folders: Downloads, notes, the ledger, and a clock the test moves.
final class World: @unchecked Sendable {
    let root = FileManager.default.temporaryDirectory.appending(path: "capture-\(UUID().uuidString)")
    let claude = FakeClaude()
    private let lock = NSLock()
    private var _events: [Capturer.Event] = []
    /// How far ahead of the real time the capture's clock runs, so new files count as finished writing.
    var ahead: TimeInterval = 10
    lazy var notes = try! NotesStore(folder: root.appending(path: "notes"), index: nil, calendar: calendar)

    var downloads: URL { root.appending(path: "Downloads") }
    var ledger: URL { root.appending(path: "capture.json") }
    var events: [Capturer.Event] { lock.withLock { _events } }
    var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        return calendar
    }

    /// Capture starts counting from a moment ago, so every file a test writes is new to it.
    init(startedEarlier: Bool = true) {
        try? FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        if startedEarlier { LedgerFile(url: ledger).save(Ledger(since: Date.now.addingTimeInterval(-5))) }
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    /// A capture as Case runs one. Several made from one world share the ledger, like restarts.
    func capturer(concurrency: Int = 2, ahead: Bool = true, places: FilePlaces? = nil) async -> Capturer {
        let capturer = Capturer(folder: downloads, ledger: ledger, notes: notes, places: places, concurrency: concurrency,
                                now: { [unowned self] in Date.now.addingTimeInterval(ahead ? self.ahead : 0) },
                                classify: claude.answer)
        await capturer.onEvent { [weak self] event in self?.lock.withLock { self?._events.append(event) } }
        return capturer
    }

    var saved: [Capturer.Saved] {
        events.compactMap { if case .saved(let saved) = $0 { saved } else { nil } }
    }

    func notesSaved() async throws -> [Entry] {
        try await notes.days(from: Day("2000-01-01")!, to: Day("2100-01-01")!).flatMap(\.entries)
    }
}
