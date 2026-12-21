import XCTest
import AppKit
@testable import DocumentXPC

#if DEBUG
final class DocumentReceivedPDFProfileLookupTests: XCTestCase {
    private func parts(_ space: CGColorSpace) throws -> (metadata: Data, pixels: NSData) {
        let image = try makeTestImage(width: 16, height: 12, space: space, half: true) { context in
            context.setFillColor(CGColor(srgbRed: 0.27, green: 0.61, blue: 0.93, alpha: 0.7))
            context.fill(CGRect(x: 0, y: 0, width: 16, height: 12))
        }
        return try XCTUnwrap(DocumentReceivedPDFWire.encodeParts(metadata: DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 16, height: 12)), image: image))
    }

    private func withDisplayProvider(_ body: (_ set: (CGColorSpace) -> Void, _ queries: () -> Int) throws -> Void) throws {
        let initial = try XCTUnwrap(CGColorSpace(name: CGColorSpace.adobeRGB1998))
        var current = initial
        var count = 0
        DocumentReceivedPDFWire.testDisplayColorSpace = { count += 1; return current }
        defer { DocumentReceivedPDFWire.testDisplayColorSpace = nil }
        try body({ current = $0 }, { count })
    }

    func testMatchingAndInFlightProfilesAvoidRepeatedLookupsAndRefreshOnChange() throws {
        let adobe = try XCTUnwrap(CGColorSpace(name: CGColorSpace.adobeRGB1998))
        let romm = try XCTUnwrap(CGColorSpace(name: CGColorSpace.rommrgb))
        try withDisplayProvider { _, queries in
            for _ in 0 ..< 4 {
                let reply = try parts(adobe)
                let page = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: reply.metadata, pixels: reply.pixels))
                XCTAssertEqual(page.image.colorSpace, adobe)
                XCTAssertEqual(try XCTUnwrap(page.image.dataProvider?.data) as Data, reply.pixels as Data)
            }
            XCTAssertEqual(queries(), 1)
        }
        try withDisplayProvider { set, queries in
            let reply = try parts(adobe)
            set(romm)
            XCTAssertEqual(try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: reply.metadata, pixels: reply.pixels)).image.colorSpace, adobe)
            XCTAssertEqual(queries(), 1)
            let updated = try parts(romm)
            XCTAssertEqual(try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: updated.metadata, pixels: updated.pixels)).image.colorSpace, romm)
            XCTAssertEqual(queries(), 2)
            XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: reply.metadata, pixels: reply.pixels))
            XCTAssertTrue(DocumentReceivedPDFWire.hasDisplayProfileMismatch(metadata: reply.metadata, pixels: reply.pixels))
        }
        try withDisplayProvider { set, queries in
            set(romm)
            let new = try parts(romm)
            set(adobe)
            _ = try parts(adobe)
            set(romm)
            let before = queries()
            for _ in 0 ..< 3 {
                XCTAssertEqual(try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: new.metadata, pixels: new.pixels)).image.colorSpace, romm)
            }
            XCTAssertEqual(queries() - before, 1)
        }
    }

    func testUntrustedFingerprintRejectedAndStandardProfilesNeverQueryDisplay() throws {
        let adobe = try XCTUnwrap(CGColorSpace(name: CGColorSpace.adobeRGB1998))
        try withDisplayProvider { _, _ in
            let reply = try parts(adobe)
            var forged = reply.metadata
            forged[28] ^= 0xff
            XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: forged, pixels: reply.pixels))
            XCTAssertTrue(DocumentReceivedPDFWire.hasDisplayProfileMismatch(metadata: forged, pixels: reply.pixels))
            XCTAssertEqual(try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: reply.metadata, pixels: reply.pixels)).image.colorSpace, adobe)
        }
        DocumentReceivedPDFWire.testDisplayColorSpace = { XCTFail("standard profile queried the display"); return CGColorSpaceCreateDeviceRGB() }
        defer { DocumentReceivedPDFWire.testDisplayColorSpace = nil }
        let linear = try XCTUnwrap(CGColorSpace(name: CGColorSpace.extendedLinearSRGB))
        let reply = try parts(linear)
        XCTAssertEqual(try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: reply.metadata, pixels: reply.pixels)).image.colorSpace, linear)
    }
}
#endif
