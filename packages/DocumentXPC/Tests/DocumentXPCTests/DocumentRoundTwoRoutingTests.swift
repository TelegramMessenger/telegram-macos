import XCTest
import AppKit
@testable import DocumentXPC

final class DocumentRoundTwoRoutingTests: XCTestCase {
    private var root: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    private func pdf() throws -> Data {
        let data = NSMutableData()
        var bounds = CGRect(x: 0, y: 0, width: 24, height: 16)
        let consumer = try XCTUnwrap(CGDataConsumer(data: data))
        let context = try XCTUnwrap(CGContext(consumer: consumer, mediaBox: &bounds, nil))
        context.beginPDFPage(nil)
        context.endPDFPage()
        context.closePDF()
        return data as Data
    }

    func testEveryAppKitAcceptedPDFPrefixRequiresReceivedService() throws {
        let original = try pdf()
        for prefix in ["%PDF\n", "%PDF\r", "%PDF ", "%PDFx", "%PDF"] {
            let data = Data(prefix.utf8) + original
            let image = try XCTUnwrap(NSImage(data: data))
            XCTAssertTrue(image.representations.contains { $0 is NSPDFImageRep }, prefix.debugDescription)
            XCTAssertTrue(DocumentReceivedMedia.requiresPDFService(data, isLocal: false), prefix.debugDescription)
            XCTAssertFalse(DocumentReceivedMedia.requiresPDFService(data, isLocal: true), prefix.debugDescription)
        }
    }

    func testVerticalTabPrefixedReceivedPDFNeverUsesTheAppParser() throws {
        let data = Data([0x0b]) + (try pdf())
        XCTAssertTrue(DocumentReceivedMedia.requiresPDFService(data, isLocal: false))
        XCTAssertFalse(DocumentReceivedMedia.requiresPDFService(data, isLocal: true))
    }

    func testUTF8BOMPrefixedReceivedPDFNeverUsesTheAppParser() throws {
        let data = Data([0xef, 0xbb, 0xbf]) + (try pdf())
        XCTAssertTrue(DocumentReceivedMedia.requiresPDFService(data, isLocal: false))
        XCTAssertFalse(DocumentReceivedMedia.requiresPDFService(data, isLocal: true))
    }

    func testUTF16BOMPrefixedReceivedPDFNeverUsesTheAppParser() throws {
        for prefix in [Data([0xfe, 0xff]), Data([0xff, 0xfe])] {
            let data = prefix + (try pdf())
            XCTAssertTrue(DocumentReceivedMedia.requiresPDFService(data, isLocal: false))
            XCTAssertFalse(DocumentReceivedMedia.requiresPDFService(data, isLocal: true))
        }
    }

    func testReceivedPDFAtEveryAppKitProbeOffsetRequiresTheService() throws {
        let original = try pdf()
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

    func testGalleryRoutingUsesRecognitionServiceOnlyForPhotoItems() throws {
        let gallery = try String(contentsOf: root.appendingPathComponent("packages/GalleryUI/Sources/GalleryUI/GalleryRecognition.swift"))
        XCTAssertTrue(gallery.contains("if let item = item as? MGalleryPhotoItem"))
        XCTAssertTrue(gallery.contains("TextRecognizing.recognize("))
        XCTAssertFalse(gallery.contains("recognizeLocal"))
    }
}
