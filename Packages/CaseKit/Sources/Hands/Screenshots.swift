import AppKit
import AVFoundation
import CaseCore
import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum Screenshots {
    static let mark = "com.apple.metadata:kMDItemIsScreenCapture"
    static let recordingMark = "com.apple.metadata:kMDItemIsScreenRecording"
    static let freshFor: TimeInterval = 120

    public struct Image: Sendable, Equatable {
        public var png: Data
        public var tiff: Data
    }

    public static func folder(chosen: String? = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location")) -> URL {
        guard let chosen, !chosen.isEmpty else { return .desktopDirectory }
        let url = URL(filePath: (chosen as NSString).expandingTildeInPath, directoryHint: .isDirectory)
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) && isFolder.boolValue ? url : .desktopDirectory
    }

    // Only this Mac's Screenshot app writes the mark, so a screenshot someone sent doesn't count.
    public static func isScreenshot(_ url: URL) -> Bool {
        isFinished(url, .image) && has(mark, url)
    }

    public static func isRecording(_ url: URL) -> Bool {
        isFinished(url, .movie) && (has(recordingMark, url) || has(mark, url))
    }

    private static func isFinished(_ url: URL, _ kind: UTType) -> Bool {
        guard !PartialFiles.isUnfinished(url.lastPathComponent) else { return false }
        return (try? url.resourceValues(forKeys: [.contentTypeKey]).contentType)?.conforms(to: kind) ?? false
    }

    private static func has(_ mark: String, _ url: URL) -> Bool { getxattr(url.path, mark, nil, 0, 0, 0) >= 0 }

    static func add(_ mark: String, to url: URL) {
        guard let yes = try? PropertyListSerialization.data(fromPropertyList: true, format: .binary, options: 0) else { return }
        _ = yes.withUnsafeBytes { setxattr(url.path, mark, $0.baseAddress, $0.count, 0, 0) }
    }

    public static func isScreenshot(png: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(png as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        else { return false }
        return exif[kCGImagePropertyExifUserComment] as? String == "Screenshot"
    }

    public static func newest(in folder: URL, besides known: Set<UInt64>, now: Date = .now) -> URL? {
        files(in: folder)
            .filter { !known.contains($0.id) && now.timeIntervalSince($0.created) < freshFor && isScreenshot($0.url) }
            .max { $0.created < $1.created }?.url
    }

    public static func newestRecording(in folder: URL, besides known: Set<UInt64>, now: Date = .now) -> URL? {
        files(in: folder)
            .filter { !known.contains($0.id) && now.timeIntervalSince($0.changed) < freshFor && isRecording($0.url) }
            .max { $0.changed < $1.changed }?.url
    }

    // Keyed by file number, so renaming a screenshot doesn't make it new, but the half-written one macOS renames into place does.
    public static func finished(in folder: URL) -> Set<UInt64> {
        Set(files(in: folder).filter { !PartialFiles.isUnfinished($0.url.lastPathComponent) }.map(\.id))
    }

    private static func files(in folder: URL) -> [(url: URL, id: UInt64, created: Date, changed: Date)] {
        let keys: Set<URLResourceKey> = [.creationDateKey, .contentModificationDateKey, .isRegularFileKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys))) ?? []
        return urls.compactMap { url in
            guard let values = try? url.resourceValues(forKeys: keys), values.isRegularFile == true, let created = values.creationDate,
                  let id = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.systemFileNumber] as? UInt64
            else { return nil }
            return (url, id, created, values.contentModificationDate ?? created)
        }
    }

    @concurrent
    public static func image(of url: URL) async -> Image? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              let tiff = encode(image, as: .tiff, [kCGImagePropertyTIFFDictionary: [kCGImagePropertyTIFFCompression: 5]])
        else { return nil }
        let png = CGImageSourceGetType(source) as String? == UTType.png.identifier ? try? Data(contentsOf: url) : encode(image, as: .png)
        return png.map { Image(png: $0, tiff: tiff) }
    }

    private static func encode(_ image: CGImage, as type: UTType, _ properties: [CFString: Any] = [:]) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }

    @concurrent
    public static func recording(at url: URL) async -> (seconds: Int, picture: CGImage?)? {
        let video = AVURLAsset(url: url)
        guard let length = try? await video.load(.duration).seconds, length.isFinite, length > 0 else { return nil }
        let frames = AVAssetImageGenerator(asset: video)
        frames.appliesPreferredTrackTransform = true
        frames.maximumSize = CGSize(width: 160, height: 160)
        return (max(1, Int(length.rounded())), try? await frames.image(at: .zero).image)
    }

    @concurrent
    public static func thumbnail(of url: URL) async -> CGImage? {
        CGImageSourceCreateWithURL(url as CFURL, nil).flatMap(thumbnail)
    }

    @concurrent
    public static func thumbnail(of png: Data) async -> CGImage? {
        CGImageSourceCreateWithData(png as CFData, nil).flatMap(thumbnail)
    }

    private static func thumbnail(_ source: CGImageSource) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 160,
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

@MainActor
public final class Clipboard {
    public enum Change: Equatable {
        case none
        case changed(Int)
        case screenshot(Data, Int)
    }

    private let pasteboard: NSPasteboard
    private var seen: Int

    public init(_ pasteboard: NSPasteboard = .general) {
        self.pasteboard = pasteboard
        seen = pasteboard.changeCount
    }

    public var count: Int { pasteboard.changeCount }

    public func check() -> Change {
        let count = pasteboard.changeCount
        guard count != seen else { return .none }
        seen = count
        guard pasteboard.types?.first == .png, let png = pasteboard.data(forType: .png), Screenshots.isScreenshot(png: png) else {
            return .changed(count)
        }
        return .screenshot(png, count)
    }

    public func copy(_ image: Screenshots.Image) -> Int {
        pasteboard.clearContents()
        pasteboard.setData(image.png, forType: .png)
        pasteboard.setData(image.tiff, forType: .tiff)
        seen = pasteboard.changeCount
        return seen
    }
}
