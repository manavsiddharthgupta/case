import CoreGraphics
import Foundation
@testable import Hands
import ImageIO
import Testing
import UniformTypeIdentifiers

struct ScreenshotsTests {
    private let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "screenshots-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    enum Mark { case none, comment, attribute }

    private func png(_ name: String, width: Int = 40, height: Int = 30, marked mark: Mark = .comment) throws -> URL {
        let url = folder.appending(path: name)
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0.7, blue: 0.1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let image = try #require(context.makeImage())
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        let comment = [kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "Screenshot"]] as CFDictionary
        CGImageDestinationAddImage(destination, image, mark == .comment ? comment : nil)
        #expect(CGImageDestinationFinalize(destination))
        if mark == .attribute {
            let flag = try PropertyListSerialization.data(fromPropertyList: true, format: .binary, options: 0)
            _ = flag.withUnsafeBytes { setxattr(url.path, Screenshots.mark, $0.baseAddress, flag.count, 0, 0) }
        }
        return url
    }

    @Test func knowsAScreenshotByWhatMacOSWritesNotItsName() throws {
        #expect(Screenshots.isScreenshot(try png("Bildschirmfoto.png")))
        #expect(Screenshots.isScreenshot(try png("older Mac.png", marked: .attribute)))
        #expect(!Screenshots.isScreenshot(try png("Screenshot 2026-12-06 at 10.00.00.png", marked: .none)))
    }

    @Test func aHalfWrittenScreenshotIsIgnored() throws {
        #expect(!Screenshots.isScreenshot(try png(".Screenshot 2026-12-06 at 10.00.00.png")))
    }

    @Test func picksTheNewScreenshotAndSkipsOnesAlreadyThere() throws {
        let old = try png("old.png")
        let new = try png("new.png")
        _ = try png("photo.png", marked: .none)
        #expect(Screenshots.newest(in: folder, besides: [old.lastPathComponent])?.lastPathComponent == new.lastPathComponent)
        #expect(Screenshots.newest(in: folder, besides: [old.lastPathComponent, new.lastPathComponent]) == nil)
    }

    @Test func anOldScreenshotMovedInDoesNotCount() throws {
        _ = try png("from last week.png")
        #expect(Screenshots.newest(in: folder, besides: [], now: .now + 600) == nil)
    }

    @Test func knowsAClipboardScreenshotFromACopiedImage() throws {
        #expect(Screenshots.isScreenshot(try Data(contentsOf: png("shot.png"))))
        #expect(!Screenshots.isScreenshot(try Data(contentsOf: png("copied from a page.png", marked: .none))))
    }

    @Test func keepsAClipboardScreenshotAndClearsOutOldOnes() throws {
        let png = try Data(contentsOf: png("shot.png"))
        let kept = folder.appending(path: "kept", directoryHint: .isDirectory)
        let lastWeek = try Screenshots.keep(png, in: kept, now: .now - 8 * 86_400)
        try FileManager.default.setAttributes([.creationDate: Date.now - 8 * 86_400], ofItemAtPath: lastWeek.path)
        let today = try Screenshots.keep(png, in: kept)
        #expect(Screenshots.isScreenshot(today))
        #expect(!FileManager.default.fileExists(atPath: lastWeek.path))
    }

    @Test func aBigScreenshotIsShrunkForClaude() async throws {
        let url = try png("retina.png", width: 3024, height: 1964)
        let picture = try #require(await Screenshots.picture(of: url))
        let source = try #require(CGImageSourceCreateWithData(picture.data as CFData, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        #expect(picture.type == "image/jpeg")
        #expect(Double(max(image.width, image.height)) <= Control.longestSide)
        #expect(Double(image.width * image.height) <= Control.mostPixels + 2_000)
    }
}
