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

    func testGalleryRoutingTypechecksWithPhotoMediaOnlyOnPhotoSubclass() throws {
        let gallery = try String(contentsOf: root.appendingPathComponent("packages/GalleryUI/Sources/GalleryUI/GalleryRecognition.swift"))
        let start = try XCTUnwrap(gallery.range(of: "            let isLocalImage: Bool"))
        let end = try XCTUnwrap(gallery.range(of: "            let recognize =", range: start.upperBound ..< gallery.endIndex))
        let routing = String(gallery[start.lowerBound ..< end.lowerBound])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("gallery-routing-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("GalleryRouting.swift")
        let fixture = """
        import Foundation
        class MediaResource {}
        class LocalFileMediaResource: MediaResource {}
        class LocalFileReferenceMediaResource: MediaResource {}
        struct Representation { let resource: MediaResource }
        struct Media { let representations: [Representation] }
        enum DocumentReference { case local; case remote }
        struct SecureDocument { let document: DocumentReference }
        enum Entry { case secureIdDocument(SecureDocument, Int); case image }
        class MGalleryItem { var entry: Entry { .image } }
        final class MGalleryPhotoItem: MGalleryItem { let media = Media(representations: []) }
        func largestImageRepresentation(_ values: [Representation]) -> Representation? { values.last }
        final class GalleryRecognition {
            private let item: MGalleryPhotoItem
            init?(_ item: MGalleryItem) {
                if let item = item as? MGalleryPhotoItem { self.item = item } else { return nil }
        \(routing)
                _ = isLocalImage
            }
        }
        """
        try fixture.write(to: source, atomically: true, encoding: .utf8)
        let compiler = Process()
        let diagnostics = Pipe()
        compiler.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        compiler.arguments = ["swiftc", "-typecheck", source.path, "-module-cache-path", directory.appendingPathComponent("module-cache").path]
        compiler.standardOutput = diagnostics
        compiler.standardError = diagnostics
        try compiler.run()
        let output = diagnostics.fileHandleForReading.readDataToEndOfFile()
        compiler.waitUntilExit()
        XCTAssertEqual(compiler.terminationStatus, 0, String(decoding: output, as: UTF8.self))
    }
}
