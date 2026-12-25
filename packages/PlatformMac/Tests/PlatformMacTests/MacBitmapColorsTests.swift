import LoomUI
import XCTest
@testable import PlatformMac

final class MacBitmapColorsTests: XCTestCase {
    private func pattern(_ width: Int, _ height: Int, space: CFString = CGColorSpace.sRGB) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: space)!, bitmapInfo: LoomBitmap.bgra)!
        for index in 0 ..< width * height {
            let x = index % width, y = index / width
            context.setFillColor(red: CGFloat(x) / CGFloat(width), green: CGFloat(y) / CGFloat(height), blue: CGFloat((x * 7 + y * 13) % 32) / 31, alpha: CGFloat((x + y) % 5 + 1) / 5)
            context.fill(CGRect(x: x, y: y, width: 1, height: 1))
        }
        return context.makeImage()!
    }

    func testAverageColorsMatchASinglePixelBitmap() throws {
        let space = try XCTUnwrap(PlatformColorSpace(deviceColorSpace))
        for image in [pattern(1, 1), pattern(37, 23), pattern(400, 800), pattern(64, 48, space: CGColorSpace.displayP3)] {
            let context = CGContext.bitmap(size: CGSize(width: 1, height: 1), scale: 1)
            context.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            XCTAssertEqual(MacPlatform().averageColor(of: image, in: space), PlatformColor(context.colorAt(.zero)))
        }
        XCTAssertNil(MacPlatform().averageColor(of: NSObject(), in: space))
    }
}
