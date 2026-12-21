import XCTest
import AppKit
@testable import DocumentXPC

final class DocumentRoundTwoRoutingTests: XCTestCase {
    func testOnlyReceivedPDFHeadersRequireTheService() {
        let pdf = Data("%PDF-1.7\nbody".utf8)
        XCTAssertTrue(DocumentReceivedMedia.requiresPDFService(pdf, isLocal: false))
        XCTAssertTrue(DocumentReceivedMedia.requiresPDFService(Data(repeating: 0x20, count: 1000) + pdf, isLocal: false))
        XCTAssertFalse(DocumentReceivedMedia.requiresPDFService(pdf, isLocal: true))
        for data in [Data(), Data("<svg>%PDF-1.7</svg>".utf8), Data([0x1f, 0x8b, 8, 0]), Data([137, 80, 78, 71, 13, 10, 26, 10]), Data(repeating: 0x20, count: 1024) + pdf] {
            XCTAssertFalse(DocumentReceivedMedia.requiresPDFService(data, isLocal: false))
        }
    }

    func testEveryAppKitAcceptedPDFPrefixRequiresReceivedService() throws {
        let original = try makeTestPDF()
        for prefix in ["%PDF\n", "%PDF\r", "%PDF ", "%PDFx", "%PDF"] {
            let data = Data(prefix.utf8) + original
            let image = try XCTUnwrap(NSImage(data: data))
            XCTAssertTrue(image.representations.contains { $0 is NSPDFImageRep }, prefix.debugDescription)
            XCTAssertTrue(DocumentReceivedMedia.requiresPDFService(data, isLocal: false), prefix.debugDescription)
            XCTAssertFalse(DocumentReceivedMedia.requiresPDFService(data, isLocal: true), prefix.debugDescription)
        }
    }

    func testVerticalTabPrefixedReceivedPDFNeverUsesTheAppParser() throws {
        let data = Data([0x0b]) + (try makeTestPDF())
        XCTAssertTrue(DocumentReceivedMedia.requiresPDFService(data, isLocal: false))
        XCTAssertFalse(DocumentReceivedMedia.requiresPDFService(data, isLocal: true))
    }

    func testUTF8BOMPrefixedReceivedPDFNeverUsesTheAppParser() throws {
        let data = Data([0xef, 0xbb, 0xbf]) + (try makeTestPDF())
        XCTAssertTrue(DocumentReceivedMedia.requiresPDFService(data, isLocal: false))
        XCTAssertFalse(DocumentReceivedMedia.requiresPDFService(data, isLocal: true))
    }

    func testUTF16BOMPrefixedReceivedPDFNeverUsesTheAppParser() throws {
        for prefix in [Data([0xfe, 0xff]), Data([0xff, 0xfe])] {
            let data = prefix + (try makeTestPDF())
            XCTAssertTrue(DocumentReceivedMedia.requiresPDFService(data, isLocal: false))
            XCTAssertFalse(DocumentReceivedMedia.requiresPDFService(data, isLocal: true))
        }
    }

    func testReceivedPDFAtEveryAppKitProbeOffsetRequiresTheService() throws {
        let original = try makeTestPDF()
        for count in 1 ... 3 {
            for value in UInt8.min ... UInt8.max {
                let data = Data(repeating: value, count: count) + original
                XCTAssertTrue(DocumentReceivedMedia.requiresPDFService(data, isLocal: false), "\(count):\(value)")
                XCTAssertFalse(DocumentReceivedMedia.requiresPDFService(data, isLocal: true))
            }
        }
    }

    func testBitmapAndSVGContainingPDFTextRetainBetaRoute() throws {
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 3, pixelsHigh: 2, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 12, bitsPerPixel: 32))
        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:])) + Data("%PDF-1.7".utf8)
        XCTAssertFalse(DocumentReceivedMedia.requiresPDFService(png, isLocal: false))
        XCTAssertNotNil(NSImage(data: png))
        XCTAssertFalse(DocumentReceivedMedia.requiresPDFService(Data("<svg xmlns=\"http://www.w3.org/2000/svg\"><text>%PDF-1.7</text></svg>".utf8), isLocal: false))
    }
}
