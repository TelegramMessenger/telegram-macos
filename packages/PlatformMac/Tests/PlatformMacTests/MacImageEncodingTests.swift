import AppKit
import PlatformServices
import XCTest
@testable import PlatformMac

final class MacImageEncodingTests: XCTestCase {
    func testTheInstalledCompressorIsAskedFirstAndImageIOEncodesTheRest() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage()), services = MacPlatform.makePlatformServices()
        let installed = MacPlatform.compressJPEG
        defer { MacPlatform.compressJPEG = installed }
        var asked: [Int32] = []
        MacPlatform.compressJPEG = { source, quality in
            XCTAssertTrue(source === image)
            asked.append(quality)
            return quality == 75 ? Data([1, 2]) : nil
        }
        XCTAssertEqual(services.jpegData(image, quality: 0.75), Data([1, 2]))
        let encoded = try XCTUnwrap(services.jpegData(image, quality: 0.2))
        XCTAssertEqual(Array(encoded.prefix(2)), [0xFF, 0xD8])
        let decoded = try XCTUnwrap(NSBitmapImageRep(data: encoded))
        XCTAssertEqual([decoded.pixelsWide, decoded.pixelsHigh], [8, 4])
        XCTAssertNil(services.jpegData(NSObject(), quality: 1))
        XCTAssertEqual(asked, [75, 20])
    }

    func testPngDataEncodesCGImageAndRejectsOtherObjects() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage()), services = MacPlatform.makePlatformServices()
        let encoded = try XCTUnwrap(services.pngData(image))
        XCTAssertEqual(Array(encoded.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        let decoded = try XCTUnwrap(NSBitmapImageRep(data: encoded))
        XCTAssertEqual([decoded.pixelsWide, decoded.pixelsHigh], [8, 4])
        XCTAssertNil(services.pngData(NSObject()))
        XCTAssertNil(Platform.headless().pngData(image))
    }
}
