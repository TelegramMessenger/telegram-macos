import XCTest
import AppKit
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentSizedImageTests: XCTestCase {
    func testSizedVectorMatchesNativePreviewRasterAndLogicalSize() throws {
        let bytes = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"80\" height=\"40\"><rect width=\"80\" height=\"40\" fill=\"red\"/><circle cx=\"25\" cy=\"17\" r=\"11\" fill=\"blue\"/></svg>".utf8)
        let size = CGSize(width: 60, height: 60)
        let native = try XCTUnwrap(NSImage(data: bytes))
        let preview = NSImage(size: size)
        preview.addRepresentation(try XCTUnwrap(native.bestRepresentation(for: CGRect(origin: .zero, size: size), context: nil, hints: nil)))
        let expected = try XCTUnwrap(preview.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let input = DocumentFaviconInput(data: bytes, size: size, scale: 1, allowSVG: false)
        let reply = try XCTUnwrap(DocumentNativeParser.parse(data: XCTUnwrap(DocumentWire.encode(input)), kind: 6, surface: nil))
        let output = try XCTUnwrap(DocumentWire.decode(DocumentImagePreview.self, data: reply))
        XCTAssertEqual(output.size, size)
        XCTAssertEqual(output.width, expected.width)
        XCTAssertEqual(output.height, expected.height)
        let context = try XCTUnwrap(CGContext(data: nil, width: expected.width, height: expected.height, bitsPerComponent: 8, bytesPerRow: expected.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
        context.setBlendMode(.copy)
        context.draw(expected, in: CGRect(x: 0, y: 0, width: expected.width, height: expected.height))
        XCTAssertEqual(output.data, Data(bytes: try XCTUnwrap(context.data), count: expected.width * expected.height * 4))
    }

    func testSizedImageIdentityOmitsSizeAndWireHints() throws {
        let bytes = Data("fatal icon PDF".utf8)
        for size in [CGSize(width: 60, height: 60), CGSize(width: 120, height: 120)] {
            let input = DocumentFaviconInput(data: bytes, size: size, scale: 1, allowSVG: false)
            XCTAssertEqual(DocumentClient.nativeIdentityData(try XCTUnwrap(DocumentWire.encode(input)), kind: 6), bytes)
        }
    }
}
