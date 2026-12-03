import XCTest
import AppKit
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentNaturalResolutionTests: XCTestCase {
    func testNaturalImportKeepsNativePixelsWhenLogicalSizeDiffers() throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 80, pixelsHigh: 120, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 320, bitsPerPixel: 32))
        bitmap.size = CGSize(width: 40, height: 60)
        memset(try XCTUnwrap(bitmap.bitmapData), 128, 320 * 120)
        let data = try XCTUnwrap(bitmap.representation(using: .tiff, properties: [:]))
        let native = try XCTUnwrap(NSImage(data: data))
        let expected = try XCTUnwrap(native.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertNotEqual(native.size.width, CGFloat(expected.width))
        let reply = try XCTUnwrap(DocumentParser.renderNaturalReply(data: data, page: 0, includeText: false))
        let actual = try XCTUnwrap(DocumentNaturalWire.decode(reply))
        XCTAssertEqual(actual.image.width, expected.width)
        XCTAssertEqual(actual.image.height, expected.height)
        XCTAssertEqual(actual.imageSize, native.size)
    }
}
