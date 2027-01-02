import LoomUI
import XCTest
@testable import PlatformMac

final class MacBitmapColorsTests: XCTestCase {
    func testAverageColorsMatchASinglePixelBitmap() throws {
        let space = try XCTUnwrap(PlatformColorSpace(deviceColorSpace))
        let rgb = CGColorSpace.sRGB
        for (width, height, profile) in [(1, 1, rgb), (37, 23, rgb), (400, 800, rgb), (64, 48, CGColorSpace.displayP3)] {
            let image = try XCTUnwrap(MacColorMatrixTests.pattern(width: width, height: height, info: LoomBitmap.bgra, space: profile).makeImage())
            let context = CGContext.bitmap(size: CGSize(width: 1, height: 1), scale: 1)
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            XCTAssertEqual(MacPlatform().averageColor(of: image, in: space), PlatformColor(context.colorAt(.zero)))
        }
        XCTAssertNil(MacPlatform().averageColor(of: NSObject(), in: space))
    }
}
