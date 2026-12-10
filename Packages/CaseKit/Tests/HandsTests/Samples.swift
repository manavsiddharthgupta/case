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
