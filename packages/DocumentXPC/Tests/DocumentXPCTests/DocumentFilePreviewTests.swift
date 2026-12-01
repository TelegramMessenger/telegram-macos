import XCTest
import AppKit
@testable import DocumentXPC

final class DocumentFilePreviewTests: XCTestCase {
    private func fixture() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".svg")
        try Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"120\" height=\"80\"><rect width=\"120\" height=\"80\" fill=\"red\"/></svg>".utf8).write(to: url)
        return url
    }

    private func raster() throws -> NSImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 120, height: 80, bitsPerComponent: 8, bytesPerRow: 480, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(NSColor.red.cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 120, height: 80))
        return NSImage(cgImage: try XCTUnwrap(context.makeImage()), size: CGSize(width: 120, height: 80))
    }

    func testOrdinarySVGStoresSafeRasterWithoutChangingOriginal() throws {
        let url = try fixture()
        defer { try? FileManager.default.removeItem(at: url) }
        let original = try Data(contentsOf: url)
        let image = try raster()
        let done = expectation(description: "prepared")
        let request = DocumentImagePreview.prepare(at: url, render: { data, completion in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertEqual(data, original)
            completion(image)
            return DocumentCancellation()
        }, completion: { preview in
            XCTAssertEqual(preview?.size, image.size)
            XCTAssertEqual(DocumentImagePreview.stored(at: url)?.width, 120)
            XCTAssertEqual(try? Data(contentsOf: url), original)
            done.fulfill()
        })
        wait(for: [done], timeout: 3)
        request.cancel()
    }

    func testReplacementDuringRenderDoesNotCacheStalePixels() throws {
        let url = try fixture()
        defer { try? FileManager.default.removeItem(at: url) }
        let image = try raster()
        let done = expectation(description: "replaced")
        let request = DocumentImagePreview.prepare(at: url, render: { _, completion in
            try? Data("changed".utf8).write(to: url)
            completion(image)
            return DocumentCancellation()
        }, completion: { preview in
            XCTAssertNil(preview)
            XCTAssertNil(DocumentImagePreview.stored(at: url))
            done.fulfill()
        })
        wait(for: [done], timeout: 3)
        request.cancel()
    }

    func testCancelSuppressesDelayedRenderAndCacheWrite() throws {
        let url = try fixture()
        defer { try? FileManager.default.removeItem(at: url) }
        let image = try raster()
        let started = expectation(description: "started")
        let late = expectation(description: "no completion")
        late.isInverted = true
        var finish: ((NSImage?) -> Void)?
        let request = DocumentImagePreview.prepare(at: url, render: { _, completion in
            finish = completion
            started.fulfill()
            return DocumentCancellation()
        }, completion: { _ in late.fulfill() })
        wait(for: [started], timeout: 3)
        request.cancel()
        finish?(image)
        wait(for: [late], timeout: 0.1)
        XCTAssertNil(DocumentImagePreview.stored(at: url))
    }

    func testBitmapAndMissingFilesNeverReachDocumentParser() throws {
        let image = try raster()
        let bitmap = NSBitmapImageRep(cgImage: try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil)))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        for input in [url, url.appendingPathExtension("missing")] {
            let done = expectation(description: "bitmap or missing")
            let request = DocumentImagePreview.prepare(at: input, render: { _, _ in
                XCTFail("unexpected document parse")
                return DocumentCancellation()
            }, completion: { preview in XCTAssertNil(preview); done.fulfill() })
            wait(for: [done], timeout: 3)
            request.cancel()
        }
    }
}
