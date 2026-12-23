import AppKit
import PlatformServices
import XCTest
@testable import PlatformMac

final class MacLosslessImageEncodingTests: XCTestCase {
    private func image(space: CFString, float: Bool = false) throws -> CGImage {
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | (float ? CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue : 0)
        let context = try XCTUnwrap(CGContext(data: nil, width: 32, height: 16, bitsPerComponent: float ? 16 : 8, bytesPerRow: 0,
                                              space: XCTUnwrap(CGColorSpace(name: space)), bitmapInfo: info))
        for x in 0 ..< 32 {
            context.setFillColor(CGColor(red: CGFloat(x) / 31, green: 0.4, blue: CGFloat(x % 3) / 2, alpha: 1))
            context.fill(CGRect(x: x, y: 0, width: 1, height: 16))
        }
        return try XCTUnwrap(context.makeImage())
    }

    func testPNGKeepsPixelsAndColorSpace() throws {
        let source = try image(space: CGColorSpace.displayP3)
        let data = try XCTUnwrap(MacPlatform.makePlatformServices().pngData(source))
        XCTAssertEqual(Array(data.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        let decoded = try XCTUnwrap(NSBitmapImageRep(data: data)?.cgImage)
        XCTAssertEqual(PlatformImage(decoded).pixels(width: 32, height: 16, colorSpace: .named(CGColorSpace.displayP3 as String)),
                       PlatformImage(source).pixels(width: 32, height: 16, colorSpace: .named(CGColorSpace.displayP3 as String)))
    }

    func testTIFFKeepsFloatComponentsAndRejectsOtherObjects() throws {
        let services = MacPlatform.makePlatformServices()
        let data = try XCTUnwrap(services.tiffData(image(space: CGColorSpace.extendedSRGB, float: true)))
        let decoded = try XCTUnwrap(NSBitmapImageRep(data: data)?.cgImage)
        XCTAssertEqual([decoded.width, decoded.height, decoded.bitsPerComponent], [32, 16, 16])
        XCTAssertTrue(decoded.bitmapInfo.contains(.floatComponents))
        XCTAssertNil(services.tiffData(NSObject()))
    }
}
