@testable import Capture
import CoreGraphics
import CoreText
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

enum Sample {
    @discardableResult
    static func text(_ name: String, _ text: String, in folder: URL) throws -> URL {
        let url = folder.appending(path: name)
        try Data(text.utf8).write(to: url)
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

    @discardableResult
    static func screenshot(_ name: String, _ text: String? = nil, in folder: URL) throws -> URL {
        let url = try png(name, text, in: folder)
        let flag = try PropertyListSerialization.data(fromPropertyList: true, format: .binary, options: 0)
        _ = flag.withUnsafeBytes { setxattr(url.path, "com.apple.metadata:kMDItemIsScreenCapture", $0.baseAddress, flag.count, 0, 0) }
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
