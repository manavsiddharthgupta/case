import CoreGraphics
@testable import Hands
import Testing

/// How big a window's picture is: small enough that no Claude model shrinks it again, so positions stay exact.
struct PictureSizeTests {
    func size(_ width: Double, _ height: Double) -> (width: Double, height: Double, pixels: Double) {
        let scale = Control.pictureScale(for: CGSize(width: width, height: height))
        return (width * scale, height * scale, width * scale * height * scale)
    }

    @Test func aSmallWindowKeepsItsSize() {
        #expect(Control.pictureScale(for: CGSize(width: 900, height: 650)) == 1)
    }

    @Test func aBigWindowShrinksToFit() {
        let laptop = size(1470, 835)
        #expect(laptop.pixels <= Control.mostPixels + 1)
        #expect(abs(laptop.width / laptop.height - 1470.0 / 835) < 0.001, "the same shape")
        let wide = size(3440, 1300)
        #expect(wide.width <= Control.longestSide + 0.5)
        #expect(wide.pixels <= Control.mostPixels + 1)
    }

    @Test func aWindowWithNoSizeIsLeftAlone() {
        #expect(Control.pictureScale(for: .zero) == 1)
    }
}
