import XCTest
import AppKit
@testable import DocumentXPC

final class DocumentLargeBitmapTests: XCTestCase {
    func testBitmapImportsAndEditorKeepNativeDimensionsAcrossTransportBoundary() throws {
        for size in [(8192, 1), (8193, 1), (12000, 1000), (1000, 12000)] {
            let context = try XCTUnwrap(CGContext(data: nil, width: size.0, height: size.1, bitsPerComponent: 8, bytesPerRow: size.0 * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(CGColor(srgbRed: 0.6, green: 0.3, blue: 0.1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: size.0, height: size.1))
            let bytes = try XCTUnwrap(NSBitmapImageRep(cgImage: XCTUnwrap(context.makeImage())).representation(using: .png, properties: [:]))
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
            try bytes.write(to: file)
            defer { try? FileManager.default.removeItem(at: file) }
            let native = try XCTUnwrap(NSImage(contentsOf: file)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
            let importer = DocumentImageImport { _, completion in
                XCTFail("Decoded bitmaps must not enter a document parser")
                completion(nil)
                return DocumentCancellation()
            }
            let delivered = expectation(description: "bitmap imports")
            delivered.expectedFulfillmentCount = 2
            for source in [DocumentImageImport.Source.file(file), .data(bytes)] {
                importer.load(source) { image in
                    XCTAssertEqual(image?.size, CGSize(width: size.0, height: size.1))
                    let raster = image?.cgImage(forProposedRect: nil, context: nil, hints: nil)
                    XCTAssertEqual(raster?.width, native.width)
                    XCTAssertEqual(raster?.height, native.height)
                    delivered.fulfill()
                }
            }
            wait(for: [delivered], timeout: 5)
            let editor = DocumentImagePreview.image(at: file)
            XCTAssertEqual(editor?.cgImage(forProposedRect: nil, context: nil, hints: nil)?.width, native.width)
            XCTAssertEqual(editor?.cgImage(forProposedRect: nil, context: nil, hints: nil)?.height, native.height)
        }
        XCTAssertFalse(DocumentLimits.validPixels(width: 12000, height: 1000, bytesPerRow: 48000))
    }
}
