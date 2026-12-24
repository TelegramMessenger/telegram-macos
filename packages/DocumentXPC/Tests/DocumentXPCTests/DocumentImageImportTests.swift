import XCTest
import AppKit
@testable import DocumentXPC

final class DocumentImageImportTests: XCTestCase {
    private func bitmap() throws -> NSImage {
        NSImage(cgImage: try makeTestImage(width: 120, height: 80), size: NSSize(width: 120, height: 80))
    }

    func testEveryIconUsesTheServiceOffMainInOrder() throws {
        let result = try bitmap()
        let first = Data("%PDF-untrusted-tiff".utf8), second = try XCTUnwrap(result.tiffRepresentation)
        let submitted = expectation(description: "service"); submitted.expectedFulfillmentCount = 2
        let completed = expectation(description: "images"); completed.expectedFulfillmentCount = 2
        var seen: [Data] = [], delivered: [Int] = []
        let importer = DocumentImageImport { data, completion in
            XCTAssertFalse(Thread.isMainThread); seen.append(data); submitted.fulfill()
            DispatchQueue.global().asyncAfter(deadline: .now() + 0.01) { completion(result) }
            return DocumentCancellation()
        }
        for (index, bytes) in [first, second].enumerated() {
            importer.load(bytes) { XCTAssertTrue(Thread.isMainThread); XCTAssertNotNil($0); delivered.append(index); completed.fulfill() }
        }
        wait(for: [submitted, completed], timeout: 3)
        XCTAssertEqual(seen, [first, second])
        XCTAssertEqual(delivered, [0, 1])
        XCTAssertNil(awaitCallback { importer.load(Data(), completion: $0) })
    }

    func testCancelAndAdmissionBounds() throws {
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
        importer.load(Data("PDF".utf8)) { _ in late.fulfill() }
        wait(for: [submitted], timeout: 2)
        importer.cancel()
        wait(for: [cancelled], timeout: 2)
        reply?(try bitmap())
        wait(for: [late], timeout: 0.2)

        let bounded = DocumentImageImport<NSImage> { _, _ in DocumentCancellation() }
        let rejected = expectation(description: "bounded admission")
        rejected.expectedFulfillmentCount = 30 - DocumentLimits.maximumQueued
        for _ in 0 ..< 30 { bounded.load(Data("pending PDF".utf8)) { XCTAssertNil($0); rejected.fulfill() } }
        wait(for: [rejected], timeout: 0.5)
        bounded.cancel()
    }
}
