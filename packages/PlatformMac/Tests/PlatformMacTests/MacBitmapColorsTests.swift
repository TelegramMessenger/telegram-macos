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

    func testGradientsMatchTheNativeGradientOfTheirContext() throws {
        let colors = [PlatformColor(red: 1, green: 0.2, blue: 0), PlatformColor(red: 0, green: 0.4, blue: 1, alpha: 0.5), PlatformColor(red: 0.1, green: 0.9, blue: 0.3)]
        let start = CGPoint(x: 0, y: 24), end = CGPoint(x: 32, y: 24)
        for name in [CGColorSpace.sRGB, CGColorSpace.displayP3] {
            let space = try XCTUnwrap(CGColorSpace(name: name)), bounds = CGRect(x: 0, y: 0, width: 32, height: 24)
            func bytes(_ draw: (CGContext) -> Void) -> Data? { LoomRaster.image(in: bounds, scale: 2, flipped: false, space: space, draw: draw)?.dataProvider?.data as Data? }
            for stops in [Array(colors.prefix(2)), colors] {
                let gradient = try XCTUnwrap(CGGradient(colorsSpace: space, colors: stops.map(\.cgColor) as CFArray, locations: nil))
                let expected = try XCTUnwrap(bytes { $0.drawLinearGradient(gradient, start: start, end: end, options: []) })
                XCTAssertEqual(bytes { XCTAssertTrue(MacPlatform().drawGradient(stops, from: start, to: end, in: $0)) }, expected)
                XCTAssertNotEqual(expected, bytes { _ in })
            }
        }
        XCTAssertFalse(MacPlatform().drawGradient(colors, from: start, to: end, in: NSObject()))
    }
}
