import CoreGraphics
@testable import Hands
import Testing

/// The list's numbers drawn on a picture: amber labels where the controls are, never cut off at the edges.
struct PictureNumbersTests {
    /// A white picture.
    func blank(_ width: Int = 200, _ height: Int = 100) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue)!
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()!
    }

    /// The colour at a point measured from the top-left, as red, green and blue from 0 to 255.
    func colour(_ image: CGImage, x: Int, y: Int) -> (Int, Int, Int) {
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
        return (Int(pixel[0]), Int(pixel[1]), Int(pixel[2]))
    }

    func isAmber(_ c: (Int, Int, Int)) -> Bool { c.0 > 230 && (150 ... 210).contains(c.1) && c.2 < 60 }

    @Test func aLabelSitsAtItsControl() throws {
        let drawn = try #require(Control.drawing([.init(number: 7, at: CGPoint(x: 50, y: 30))], on: blank()))
        #expect(isAmber(colour(drawn, x: 51, y: 31)), "at the control's top-left corner")
        #expect(colour(drawn, x: 150, y: 80) == (255, 255, 255), "the rest is untouched")
    }

    @Test func labelsAtTheEdgesStayInside() throws {
        let drawn = try #require(Control.drawing([.init(number: 12, at: CGPoint(x: 198, y: 99)), .init(number: 3, at: CGPoint(x: -20, y: -5))], on: blank()))
        // Inside the labels, past their rounded corners and clear of the digits.
        #expect(isAmber(colour(drawn, x: 198, y: 92)), "pulled in from the bottom-right")
        #expect(isAmber(colour(drawn, x: 3, y: 3)), "pulled in from the top-left")
    }

    @Test func thePictureKeepsItsSize() throws {
        let drawn = try #require(Control.drawing([.init(number: 1, at: .zero)], on: blank(300, 120)))
        #expect(drawn.width == 300 && drawn.height == 120)
    }
}
