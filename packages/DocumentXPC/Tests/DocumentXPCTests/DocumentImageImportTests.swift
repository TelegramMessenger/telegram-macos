import XCTest
import AppKit
@testable import DocumentXPC

final class DocumentImageImportTests: XCTestCase {
    private func bitmap() throws -> NSImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 120, height: 80, bitsPerComponent: 8, bytesPerRow: 480, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        return NSImage(cgImage: try XCTUnwrap(context.makeImage()), size: NSSize(width: 120, height: 80))
    }

    func testUnrecognizedBytesUseServiceOffMainAndKeepOrder() throws {
        let first = Data("%PDF-untrusted-tiff".utf8)
        let second = Data("%PDF-untrusted-png".utf8)
        let result = try bitmap()
        let submitted = expectation(description: "service")
        submitted.expectedFulfillmentCount = 2
        let completed = expectation(description: "images")
        completed.expectedFulfillmentCount = 2
        var seen: [Data] = []
        var delivered: [Int] = []
        let importer = DocumentImageImport { data, completion in
            XCTAssertFalse(Thread.isMainThread)
            seen.append(data)
            submitted.fulfill()
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.01) { completion(result) }
            return DocumentCancellation()
        }
        for (index, bytes) in [first, second].enumerated() {
            importer.load(.data(bytes)) { image in
                XCTAssertTrue(Thread.isMainThread)
                XCTAssertNotNil(image)
                delivered.append(index)
                completed.fulfill()
            }
        }
        wait(for: [submitted, completed], timeout: 3)
        XCTAssertEqual(seen, [first, second])
        XCTAssertEqual(delivered, [0, 1])
    }

    func testBitmapDoesNotCallDocumentParserAndKeepsDimensions() throws {
        let image = try bitmap()
        let data = try XCTUnwrap(image.tiffRepresentation)
        let importer = DocumentImageImport { _, _ in XCTFail("Bitmap reached document parser"); return DocumentCancellation() }
        let completed = expectation(description: "bitmap")
        importer.load(.data(data)) { result in
            XCTAssertEqual(result?.size, image.size)
            completed.fulfill()
        }
        wait(for: [completed], timeout: 2)
    }

    func testCancelSuppressesLateReplyAndRecoversForNextImage() throws {
        let submitted = expectation(description: "service")
        let cancelled = expectation(description: "cancel")
        let late = expectation(description: "late callback suppressed")
        late.isInverted = true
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
    }

    func testQueuedImportsIncludeActiveWorkInAdmissionBound() {
        let importer = DocumentImageImport { _, _ in DocumentCancellation() }
        let rejected = expectation(description: "bounded admission")
        rejected.expectedFulfillmentCount = 30 - DocumentLimits.maximumQueued
        for _ in 0 ..< 30 {
            importer.load(.data(Data("pending PDF".utf8))) { image in
                XCTAssertNil(image)
                rejected.fulfill()
            }
        }
        wait(for: [rejected], timeout: 0.5)
        importer.cancel()
    }

    func testPDFNamedPNGMatchesNativeFileRejectionWithoutParsing() throws {
        let data = NSMutableData()
        var bounds = CGRect(x: 0, y: 0, width: 120, height: 80)
        let context = try XCTUnwrap(CGContext(consumer: XCTUnwrap(CGDataConsumer(data: data)), mediaBox: &bounds, nil))
        context.beginPDFPage(nil)
        context.endPDFPage()
        context.closePDF()
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        try (data as Data).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertNil(NSImage(contentsOfFile: url.path))
        let result = try bitmap()
        let importer = DocumentImageImport { _, completion in
            XCTFail("A bitmap-only file type must reject document bytes")
            completion(result)
            return DocumentCancellation()
        }
        let done = expectation(description: "native rejection")
        importer.load(.file(url)) { image in XCTAssertNil(image); done.fulfill() }
        wait(for: [done], timeout: 2)
    }

    func testFileSourceUsesSameIsolationAndFailureCompletesWithPlaceholder() throws {
        let data = Data("%PDF-file".utf8)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        try data.write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let importer = DocumentImageImport { bytes, completion in
            XCTAssertEqual(bytes, data)
            completion(nil)
            return DocumentCancellation()
        }
        let done = expectation(description: "placeholder")
        importer.load(.file(file)) { XCTAssertNil($0); done.fulfill() }
        wait(for: [done], timeout: 2)
    }
}
