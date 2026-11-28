import XCTest
import AppKit
@testable import DocumentXPC

final class DocumentReceivedPDFProfileLookupTests: XCTestCase {
    private func parts(_ space: CGColorSpace) throws -> (metadata: Data, pixels: NSData) {
        let context = try XCTUnwrap(CGContext(data: nil, width: 16, height: 12, bitsPerComponent: 16, bytesPerRow: 128, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue))
        context.setFillColor(CGColor(srgbRed: 0.27, green: 0.61, blue: 0.93, alpha: 0.7))
        context.fill(CGRect(x: 0, y: 0, width: 16, height: 12))
        return try XCTUnwrap(DocumentReceivedPDFWire.encodeParts(metadata: DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 16, height: 12)), image: try XCTUnwrap(context.makeImage())))
    }

    func testMatchingNativeProfilesAvoidRepeatedWindowServerLookups() throws {
        #if DEBUG
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.adobeRGB1998))
        var queries = 0
        DocumentReceivedPDFWire.testDisplayColorSpace = { queries += 1; return space }
        defer { DocumentReceivedPDFWire.testDisplayColorSpace = nil }
        for _ in 0 ..< 4 {
            let reply = try parts(space)
            let page = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: reply.metadata, pixels: reply.pixels))
            XCTAssertEqual(page.image.colorSpace, space)
            XCTAssertEqual(try XCTUnwrap(page.image.dataProvider?.data) as Data, reply.pixels as Data)
        }
        XCTAssertEqual(queries, 1)
        #else
        throw XCTSkip("Display lookup instrumentation requires debug build")
        #endif
    }

    func testInFlightRasterRetainsItsTrustedProfileWhenTheDisplayChanges() throws {
        #if DEBUG
        let original = try XCTUnwrap(CGColorSpace(name: CGColorSpace.adobeRGB1998))
        let changed = try XCTUnwrap(CGColorSpace(name: CGColorSpace.rommrgb))
        var current = original
        var queries = 0
        DocumentReceivedPDFWire.testDisplayColorSpace = { queries += 1; return current }
        defer { DocumentReceivedPDFWire.testDisplayColorSpace = nil }
        let reply = try parts(original)
        current = changed
        let page = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: reply.metadata, pixels: reply.pixels))
        XCTAssertEqual(page.image.colorSpace, original)
        XCTAssertEqual(try XCTUnwrap(page.image.dataProvider?.data) as Data, reply.pixels as Data)
        XCTAssertEqual(queries, 1)
        #else
        throw XCTSkip("Display lookup instrumentation requires debug build")
        #endif
    }

    func testNewRasterProfileRefreshesTheSingleTrustedEntry() throws {
        #if DEBUG
        let original = try XCTUnwrap(CGColorSpace(name: CGColorSpace.adobeRGB1998))
        let changed = try XCTUnwrap(CGColorSpace(name: CGColorSpace.rommrgb))
        var current = original
        var queries = 0
        DocumentReceivedPDFWire.testDisplayColorSpace = { queries += 1; return current }
        defer { DocumentReceivedPDFWire.testDisplayColorSpace = nil }
        let old = try parts(original)
        current = changed
        let new = try parts(changed)
        let page = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: new.metadata, pixels: new.pixels))
        XCTAssertEqual(page.image.colorSpace, changed)
        XCTAssertEqual(queries, 2)
        XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: old.metadata, pixels: old.pixels))
        XCTAssertTrue(DocumentReceivedPDFWire.hasDisplayProfileMismatch(metadata: old.metadata, pixels: old.pixels))
        XCTAssertEqual(try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: new.metadata, pixels: new.pixels)).image.colorSpace, changed)
        #else
        throw XCTSkip("Display lookup instrumentation requires debug build")
        #endif
    }

    func testUnseenReplyFingerprintRefreshesFromTheTrustedSystemProfile() throws {
        #if DEBUG
        let original = try XCTUnwrap(CGColorSpace(name: CGColorSpace.adobeRGB1998))
        let changed = try XCTUnwrap(CGColorSpace(name: CGColorSpace.rommrgb))
        var current = changed
        var queries = 0
        DocumentReceivedPDFWire.testDisplayColorSpace = { queries += 1; return current }
        defer { DocumentReceivedPDFWire.testDisplayColorSpace = nil }
        let new = try parts(changed)
        current = original
        _ = try parts(original)
        current = changed
        let before = queries
        for _ in 0 ..< 3 {
            let page = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: new.metadata, pixels: new.pixels))
            XCTAssertEqual(page.image.colorSpace, changed)
        }
        XCTAssertEqual(queries - before, 1)
        #else
        throw XCTSkip("Display lookup instrumentation requires debug build")
        #endif
    }

    func testUntrustedFingerprintCannotReplaceAValidProfile() throws {
        #if DEBUG
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.adobeRGB1998))
        DocumentReceivedPDFWire.testDisplayColorSpace = { space }
        defer { DocumentReceivedPDFWire.testDisplayColorSpace = nil }
        let reply = try parts(space)
        var forged = reply.metadata
        forged[28] ^= 0xff
        XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: forged, pixels: reply.pixels))
        XCTAssertTrue(DocumentReceivedPDFWire.hasDisplayProfileMismatch(metadata: forged, pixels: reply.pixels))
        XCTAssertEqual(try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: reply.metadata, pixels: reply.pixels)).image.colorSpace, space)
        #else
        throw XCTSkip("Display lookup instrumentation requires debug build")
        #endif
    }

    func testStandardProfilesNeverQueryTheDisplay() throws {
        #if DEBUG
        DocumentReceivedPDFWire.testDisplayColorSpace = { XCTFail("standard profile queried the display"); return CGColorSpaceCreateDeviceRGB() }
        defer { DocumentReceivedPDFWire.testDisplayColorSpace = nil }
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        let reply = try parts(space)
        XCTAssertEqual(try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: reply.metadata, pixels: reply.pixels)).image.colorSpace, space)
        #else
        throw XCTSkip("Display lookup instrumentation requires debug build")
        #endif
    }
}
