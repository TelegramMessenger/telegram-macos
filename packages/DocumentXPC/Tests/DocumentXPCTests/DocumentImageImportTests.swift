import XCTest
import AppKit
@testable import DocumentXPC

final class DocumentImageImportTests: XCTestCase {
    private func bitmap() throws -> NSImage {
        NSImage(cgImage: try makeTestImage(width: 120, height: 80), size: NSSize(width: 120, height: 80))
    }

    func testUnrecognizedBytesUseServiceOffMainInOrderAndBitmapsBypassService() throws {
        let first = Data("%PDF-untrusted-tiff".utf8), second = Data("%PDF-untrusted-png".utf8)
        let result = try bitmap()
        let submitted = expectation(description: "service"); submitted.expectedFulfillmentCount = 2
        let completed = expectation(description: "images"); completed.expectedFulfillmentCount = 2
        var seen: [Data] = [], delivered: [Int] = []
        let importer = DocumentImageImport { data, completion in
            XCTAssertFalse(Thread.isMainThread); seen.append(data); submitted.fulfill()
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.01) { completion(result) }
            return DocumentCancellation()
        }
        for (index, bytes) in [first, second].enumerated() {
            importer.load(.data(bytes)) { XCTAssertTrue(Thread.isMainThread); XCTAssertNotNil($0); delivered.append(index); completed.fulfill() }
        }
        wait(for: [submitted, completed], timeout: 3)
        XCTAssertEqual(seen, [first, second])
        XCTAssertEqual(delivered, [0, 1])

        let bypass = DocumentImageImport { _, _ in XCTFail("Bitmap reached document parser"); return DocumentCancellation() }
        let loaded: NSImage? = awaitCallback { bypass.load(.data(try! XCTUnwrap(result.tiffRepresentation)), completion: $0) }
        XCTAssertEqual(loaded?.size, result.size)
    }

    func testQueueUsesTheGivenDecoderForAnyImageType() {
        let importer = DocumentImageImport<String>(bitmap: { $0.first == 1 ? "bitmap" : nil }) { _, completion in
            completion("rendered")
            return DocumentCancellation()
        }
        XCTAssertEqual(awaitCallback { importer.load(.data(Data([1])), completion: $0) }, "bitmap")
        XCTAssertEqual(awaitCallback { importer.load(.data(Data([2])), completion: $0) }, "rendered")
        XCTAssertNil(awaitCallback { importer.load(.read { nil }, completion: $0) })
    }

    func testCancelAdmissionBoundsAndFileSourceIsolation() throws {
        let submitted = expectation(description: "service"), cancelled = expectation(description: "cancel")
        let late = expectation(description: "late callback suppressed"); late.isInverted = true
        var reply: ((NSImage?) -> Void)?
        let importer = DocumentImageImport { _, completion in
            reply = completion
            let request = DocumentCancellation()
            request.install { cancelled.fulfill() }
            submitted.fulfill()
            return request
        }
        importer.load(.data(Data("PDF".utf8))) { _ in late.fulfill() }
        wait(for: [submitted], timeout: 2)
        importer.cancel()
        wait(for: [cancelled], timeout: 2)
        reply?(try bitmap())
        let recovered = expectation(description: "recovered")
        importer.load(.data(try XCTUnwrap(bitmap().tiffRepresentation))) { XCTAssertNotNil($0); recovered.fulfill() }
        wait(for: [recovered, late], timeout: 0.2)

        let bounded = DocumentImageImport { _, _ in DocumentCancellation() }
        let rejected = expectation(description: "bounded admission")
        rejected.expectedFulfillmentCount = 30 - DocumentLimits.maximumQueued
        for _ in 0 ..< 30 { bounded.load(.data(Data("pending PDF".utf8))) { XCTAssertNil($0); rejected.fulfill() } }
        wait(for: [rejected], timeout: 0.5)
        bounded.cancel()

        let pdfURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        try makeTestPDF(width: 120, height: 80).write(to: pdfURL)
        defer { try? FileManager.default.removeItem(at: pdfURL) }
        XCTAssertNil(NSImage(contentsOfFile: pdfURL.path))
        let pdfImporter = DocumentImageImport { _, completion in XCTFail("bitmap file type must reject PDF"); completion(nil); return DocumentCancellation() }
        XCTAssertNil(awaitCallback { pdfImporter.load(.file(pdfURL), completion: $0) })

        let fileData = Data("%PDF-file".utf8)
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        try fileData.write(to: fileURL)
        defer { try? FileManager.default.removeItem(at: fileURL) }
        let fileImporter = DocumentImageImport { bytes, completion in XCTAssertEqual(bytes, fileData); completion(nil); return DocumentCancellation() }
        XCTAssertNil(awaitCallback { fileImporter.load(.file(fileURL), completion: $0) })
    }

    func testBitmapImportsAndEditorKeepNativeDimensionsAcrossTransportBoundary() throws {
        for size in [(8192, 1), (8193, 1), (12000, 1000), (1000, 12000)] {
            let cg = try makeTestImage(width: size.0, height: size.1) { $0.setFillColor(CGColor(srgbRed: 0.6, green: 0.3, blue: 0.1, alpha: 1)); $0.fill(CGRect(x: 0, y: 0, width: size.0, height: size.1)) }
            let bytes = try XCTUnwrap(NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]))
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
            try bytes.write(to: file)
            defer { try? FileManager.default.removeItem(at: file) }
            let native = try XCTUnwrap(NSImage(contentsOf: file)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
            let importer = DocumentImageImport { _, completion in XCTFail("Decoded bitmaps must not enter parser"); completion(nil); return DocumentCancellation() }
            let delivered = expectation(description: "bitmap imports"); delivered.expectedFulfillmentCount = 2
            for source in [DocumentImageImport<NSImage>.Source.file(file), .data(bytes)] {
                importer.load(source) { image in
                    XCTAssertEqual(image?.size, CGSize(width: size.0, height: size.1))
                    let raster = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                    XCTAssertEqual(raster?.width, native.width); XCTAssertEqual(raster?.height, native.height)
                    delivered.fulfill()
                }
            }
            wait(for: [delivered], timeout: 5)
        }
        XCTAssertFalse(DocumentLimits.validPixels(width: 12000, height: 1000, bytesPerRow: 48000))
    }
}
