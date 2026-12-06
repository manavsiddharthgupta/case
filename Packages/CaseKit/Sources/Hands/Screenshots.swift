import CaseCore
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Screenshots the user takes with ⇧⌘3, ⇧⌘4 or ⇧⌘5, found by what macOS writes into them rather than by name,
/// since the name changes with the Mac's language.
public enum Screenshots {
    static let mark = "com.apple.metadata:kMDItemIsScreenCapture"
    static let freshFor: TimeInterval = 120

    /// Where macOS saves screenshots: the folder chosen in the Screenshot app's Options, or the Desktop.
    public static var folder: URL {
        let desktop = URL.desktopDirectory
        guard let chosen = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location"), !chosen.isEmpty else {
            return desktop
        }
        let url = URL(filePath: (chosen as NSString).expandingTildeInPath, directoryHint: .isDirectory)
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isFolder) && isFolder.boolValue ? url : desktop
    }

    public static func isScreenshot(_ url: URL) -> Bool {
        guard !Downloads.isUnfinished(url.lastPathComponent),
              let type = try? url.resourceValues(forKeys: [.contentTypeKey]).contentType, type.conforms(to: .image)
        else { return false }
        return getxattr(url.path, mark, nil, 0, 0, 0) >= 0 || CGImageSourceCreateWithURL(url as CFURL, nil).map(saysScreenshot) == true
    }

    /// Whether a picture copied to the clipboard is a screenshot (⌃⇧⌘3 or ⌃⇧⌘4) rather than an image copied from an app.
    public static func isScreenshot(_ png: Data) -> Bool {
        CGImageSourceCreateWithData(png as CFData, nil).map(saysScreenshot) == true
    }

    /// macOS 26 writes "Screenshot" into the picture's Exif comment, in a file or on the clipboard; older versions
    /// marked the file instead.
    private static func saysScreenshot(_ source: CGImageSource) -> Bool {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        else { return false }
        return exif[kCGImagePropertyExifUserComment] as? String == "Screenshot"
    }

    /// Saves a clipboard screenshot so it can be sent like one saved to a file, and clears out ones older than a week.
    public static func keep(_ png: Data, in folder: URL = Paths.screenshots, now: Date = .now) throws -> URL {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let old = (try? files.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.creationDateKey])) ?? []
        for url in old where now.timeIntervalSince((try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? now) > 7 * 86_400 {
            try? files.removeItem(at: url)
        }
        let stamp = now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeSeparator(.omitted))
        let url = folder.appending(path: "Screenshot \(stamp)-\(UUID().uuidString.prefix(4)).png")
        try png.write(to: url)
        return url
    }

    /// The newest screenshot in `folder` that isn't in `known` and was made in the last two minutes, so an old one
    /// dragged onto the Desktop doesn't count.
    public static func newest(in folder: URL, besides known: Set<String>, now: Date = .now) -> URL? {
        let keys: [URLResourceKey] = [.creationDateKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys)) ?? []
        return urls
            .filter { !known.contains($0.lastPathComponent) && isScreenshot($0) }
            .compactMap { url in (try? url.resourceValues(forKeys: Set(keys)).creationDate).map { (url, $0) } }
            .filter { now.timeIntervalSince($0.1) < freshFor }
            .max { $0.1 < $1.1 }?.0
    }

    /// The screenshot made small enough for Claude to see it whole, as JPEG.
    @concurrent
    public static func picture(of url: URL) async -> (data: Data, type: String)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Double,
              let height = properties[kCGImagePropertyPixelHeight] as? Double
        else { return nil }
        let scale = Control.pictureScale(for: CGSize(width: width, height: height))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int((max(width, height) * scale).rounded(.down)),
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
              let data = Control.jpeg(image) else { return nil }
        return (data, Control.Picture.type)
    }
}
