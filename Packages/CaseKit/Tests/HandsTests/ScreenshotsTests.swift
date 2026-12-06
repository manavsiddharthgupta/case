import AppKit
import CoreGraphics
import Foundation
@testable import Hands
import ImageIO
import Testing
import UniformTypeIdentifiers

enum Shot {
    static func make(_ name: String, in folder: URL, type: UTType = .png, width: Int = 40, height: Int = 30,
                     marked: Bool = true, comment: Bool = true) throws -> URL {
        let url = folder.appending(path: name)
        try data(type: type, width: width, height: height, comment: comment).write(to: url)
        if marked { mark(url) }
        return url
    }

    static func data(type: UTType = .png, width: Int = 40, height: Int = 30, comment: Bool = true) throws -> Data {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0.7, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        let properties = [kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "Screenshot"]] as CFDictionary
        CGImageDestinationAddImage(destination, image, comment ? properties : nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    static func mark(_ url: URL) {
        let flag = try! PropertyListSerialization.data(fromPropertyList: true, format: .binary, options: 0)
        _ = flag.withUnsafeBytes { setxattr(url.path, Screenshots.mark, $0.baseAddress, flag.count, 0, 0) }
    }

    static func age(_ url: URL, by seconds: TimeInterval) throws {
        try FileManager.default.setAttributes([.creationDate: Date.now - seconds], ofItemAtPath: url.path)
    }
}

struct ScreenshotsTests {
    private let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "screenshots-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    // MARK: Where they're saved

    @Test func theDesktopUnlessAnotherFolderIsChosen() {
        #expect(Screenshots.folder(chosen: nil) == .desktopDirectory)
        #expect(Screenshots.folder(chosen: "") == .desktopDirectory)
        #expect(Screenshots.folder(chosen: folder.path).standardizedFileURL == folder.standardizedFileURL)
    }

    @Test func aChosenFolderThatsGoneMeansTheDesktop() throws {
        #expect(Screenshots.folder(chosen: folder.appending(path: "deleted").path) == .desktopDirectory)
        #expect(Screenshots.folder(chosen: try Shot.make("a file.png", in: folder).path) == .desktopDirectory)
    }

    @Test func aChosenFolderCanStartWithATilde() {
        #expect(Screenshots.folder(chosen: "~/").standardizedFileURL == URL.homeDirectory.standardizedFileURL)
    }

    // MARK: What counts

    @Test func knowsAScreenshotByTheMarkMacOSWritesNotItsName() throws {
        #expect(Screenshots.isScreenshot(try Shot.make("Bildschirmfoto.png", in: folder)))
        #expect(!Screenshots.isScreenshot(try Shot.make("Screenshot 2026-12-06 at 10.00.00.png", in: folder, marked: false)))
    }

    @Test func aScreenshotSomeoneSentDoesNotCount() throws {
        #expect(!Screenshots.isScreenshot(try Shot.make("from WhatsApp.png", in: folder, marked: false, comment: true)))
    }

    @Test func aHalfWrittenScreenshotIsIgnored() throws {
        #expect(!Screenshots.isScreenshot(try Shot.make(".Screenshot 2026-12-06 at 10.00.00.png", in: folder)))
    }

    @Test func aScreenRecordingIsNotAScreenshot() throws {
        let recording = folder.appending(path: "Screen Recording 2026-12-06 at 10.00.00.mov")
        try Data([0, 0, 0, 20]).write(to: recording)
        Shot.mark(recording)
        #expect(!Screenshots.isScreenshot(recording))
        #expect(Screenshots.isRecording(recording))
    }

    @Test func knowsARecordingByItsMark() throws {
        let recording = try video("Bildschirmaufnahme.mov", marked: true)
        #expect(Screenshots.isRecording(recording))
        #expect(!Screenshots.isRecording(try video("Screen Recording 2026-12-06 at 10.00.00.mov", marked: false)))
        #expect(!Screenshots.isRecording(try video(".Screen Recording.mov", marked: true)))
        #expect(!Screenshots.isRecording(try Shot.make("Screenshot.png", in: folder)))
    }

    @Test func aLongRecordingIsNewWhenItEnds() throws {
        let recording = try video("long.mov", marked: true)
        try Shot.age(recording, by: 3600)
        #expect(Screenshots.newestRecording(in: folder, besides: [])?.lastPathComponent == "long.mov")
        #expect(Screenshots.newestRecording(in: folder, besides: Screenshots.finished(in: folder)) == nil)
        #expect(Screenshots.newestRecording(in: folder, besides: [], now: .now + 600) == nil)
    }

    @Test func aBrokenRecordingGivesNothing() async throws {
        #expect(await Screenshots.recording(at: try video("broken.mov", marked: true)) == nil)
    }

    private func video(_ name: String, marked: Bool) throws -> URL {
        let url = folder.appending(path: name)
        try Data([0, 0, 0, 20]).write(to: url)
        if marked { Screenshots.add(Screenshots.recordingMark, to: url) }
        return url
    }

    @Test func otherScreenshotFormatsCount() throws {
        #expect(Screenshots.isScreenshot(try Shot.make("Screenshot.jpg", in: folder, type: .jpeg)))
        #expect(Screenshots.isScreenshot(try Shot.make("Screenshot.heic", in: folder, type: .heic)))
    }

    @Test func knowsAClipboardScreenshotFromACopiedPicture() throws {
        #expect(Screenshots.isScreenshot(png: try Shot.data()))
        #expect(!Screenshots.isScreenshot(png: try Shot.data(comment: false)))
        #expect(!Screenshots.isScreenshot(png: Data("not a picture".utf8)))
    }

    // MARK: Which one is new

    @Test func picksTheNewestNewScreenshot() throws {
        _ = try Shot.make("old.png", in: folder)
        let known = Screenshots.finished(in: folder)
        let first = try Shot.make("first.png", in: folder)
        try Shot.age(first, by: 5)
        let second = try Shot.make("second.png", in: folder)
        _ = try Shot.make("photo.png", in: folder, marked: false)
        #expect(Screenshots.newest(in: folder, besides: known)?.lastPathComponent == second.lastPathComponent)
        #expect(Screenshots.newest(in: folder, besides: Screenshots.finished(in: folder)) == nil)
        #expect(Screenshots.finished(in: folder).count == 4)
    }

    @Test func renamingAScreenshotDoesNotMakeItNew() throws {
        let shot = try Shot.make("Screenshot.png", in: folder)
        let known = Screenshots.finished(in: folder)
        try FileManager.default.moveItem(at: shot, to: folder.appending(path: "bug on login.png"))
        #expect(Screenshots.newest(in: folder, besides: known) == nil)
    }

    @Test func theHalfWrittenFileMacOSRenamesIntoPlaceIsNew() throws {
        let writing = try Shot.make(".Screenshot 2026-12-06 at 10.00.00.png", in: folder)
        let known = Screenshots.finished(in: folder)
        #expect(known.isEmpty)
        let done = folder.appending(path: "Screenshot 2026-12-06 at 10.00.00.png")
        try FileManager.default.moveItem(at: writing, to: done)
        #expect(Screenshots.newest(in: folder, besides: known)?.lastPathComponent == done.lastPathComponent)
    }

    @Test func anOldScreenshotMovedInDoesNotCount() throws {
        let shot = try Shot.make("from last week.png", in: folder)
        try Shot.age(shot, by: 7 * 86_400)
        #expect(Screenshots.newest(in: folder, besides: []) == nil)
        #expect(Screenshots.newest(in: folder, besides: [], now: .now + 600) == nil)
    }

    @Test func foldersAndAMissingFolderAreFine() throws {
        try FileManager.default.createDirectory(at: folder.appending(path: "Screenshot folder.png"), withIntermediateDirectories: true)
        #expect(Screenshots.newest(in: folder, besides: []) == nil)
        #expect(Screenshots.newest(in: folder.appending(path: "gone"), besides: []) == nil)
        #expect(Screenshots.finished(in: folder.appending(path: "gone")).isEmpty)
    }

    // MARK: The picture

    @Test func aPNGIsCopiedAsItIs() async throws {
        let shot = try Shot.make("Screenshot.png", in: folder)
        let image = try #require(await Screenshots.image(of: shot))
        #expect(image.png == (try Data(contentsOf: shot)))
        #expect(NSImage(data: image.tiff)?.size == NSSize(width: 40, height: 30))
    }

    @Test func otherFormatsBecomePNG() async throws {
        let shot = try Shot.make("Screenshot.jpg", in: folder, type: .jpeg, width: 64, height: 48)
        let image = try #require(await Screenshots.image(of: shot))
        let source = try #require(CGImageSourceCreateWithData(image.png as CFData, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.png.identifier)
        #expect(CGImageSourceCreateImageAtIndex(source, 0, nil)?.width == 64)
    }

    @Test func aBrokenFileGivesNothing() async throws {
        let broken = folder.appending(path: "Screenshot.png")
        try Data("half a picture".utf8).write(to: broken)
        #expect(await Screenshots.image(of: broken) == nil)
        #expect(await Screenshots.thumbnail(of: broken) == nil)
        #expect(await Screenshots.image(of: folder.appending(path: "deleted.png")) == nil)
    }

    @Test func theThumbnailIsSmall() async throws {
        let shot = try Shot.make("retina.png", in: folder, width: 3024, height: 1964)
        let thumbnail = try #require(await Screenshots.thumbnail(of: shot))
        #expect(max(thumbnail.width, thumbnail.height) == 160)
        let fromClipboard = try #require(await Screenshots.thumbnail(of: try Data(contentsOf: shot)))
        #expect(fromClipboard.width == thumbnail.width)
    }
}

@MainActor
final class ClipboardTests {
    private let pasteboard = NSPasteboard(name: NSPasteboard.Name("case-tests-\(UUID().uuidString)"))

    isolated deinit {
        pasteboard.releaseGlobally()
    }

    private func screenshot() throws -> Data { try Shot.data() }

    @Test func nothingNewAtFirst() {
        let clipboard = Clipboard(pasteboard)
        #expect(clipboard.check() == .none)
    }

    @Test func copiedWordsAreAChangeNotAScreenshot() {
        let clipboard = Clipboard(pasteboard)
        pasteboard.clearContents()
        pasteboard.setString("hello", forType: .string)
        #expect(clipboard.check() == .changed(pasteboard.changeCount))
        #expect(clipboard.check() == .none)
    }

    @Test func aScreenshotTakenToTheClipboard() throws {
        let clipboard = Clipboard(pasteboard)
        let png = try screenshot()
        pasteboard.clearContents()
        pasteboard.setData(png, forType: .png)
        pasteboard.setData(Data([1]), forType: .tiff)
        #expect(clipboard.check() == .screenshot(png, pasteboard.changeCount))
    }

    @Test func aPictureCopiedFromAnAppIsNotAScreenshot() throws {
        let clipboard = Clipboard(pasteboard)
        pasteboard.clearContents()
        pasteboard.setData(try Shot.data(comment: false), forType: .png)
        #expect(clipboard.check() == .changed(pasteboard.changeCount))
    }

    @Test func aScreenshotThatIsNotFirstOnTheClipboardIsNotOne() throws {
        let clipboard = Clipboard(pasteboard)
        pasteboard.clearContents()
        pasteboard.setString("a file", forType: .fileURL)
        pasteboard.setData(try screenshot(), forType: .png)
        #expect(clipboard.check() == .changed(pasteboard.changeCount))
    }

    @Test func whatCaseCopiesIsNotNewsAndPastesAsPNGOrTIFF() throws {
        let clipboard = Clipboard(pasteboard)
        let image = Screenshots.Image(png: try screenshot(), tiff: Data([7, 7]))
        let count = clipboard.copy(image)
        #expect(count == pasteboard.changeCount)
        #expect(clipboard.count == count)
        #expect(clipboard.check() == .none)
        #expect(pasteboard.types?.first == .png)
        #expect(pasteboard.data(forType: .png) == image.png)
        #expect(pasteboard.data(forType: .tiff) == image.tiff)
    }
}
