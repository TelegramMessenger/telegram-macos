import XCTest
import AppKit
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentFaviconTests: XCTestCase {
    func testFaviconWireUsesBoundedRawBytesAndRejectsTruncation() throws {
        let bytes = Data(repeating: 120, count: 4096)
        let input = DocumentFaviconInput(data: bytes, size: CGSize(width: 20, height: 20), scale: 2, allowSVG: true)
        let encoded = try XCTUnwrap(DocumentWire.encode(input))
        XCTAssertLessThanOrEqual(encoded.count, bytes.count + 48)
        let preview = DocumentImagePreview(data: bytes, width: 32, height: 32, size: CGSize(width: 16, height: 16))
        let output = try XCTUnwrap(DocumentWire.encode(preview))
        XCTAssertLessThanOrEqual(output.count, bytes.count + 48)
        for count in 0 ..< encoded.count {
            XCTAssertNil(DocumentWire.decode(DocumentFaviconInput.self, data: encoded.prefix(count)))
        }
        for count in 0 ..< output.count {
            XCTAssertNil(DocumentWire.decode(DocumentImagePreview.self, data: output.prefix(count)))
        }
        XCTAssertNil(DocumentWire.decode(DocumentImagePreview.self, data: output + Data([0])))
        XCTAssertEqual(DocumentWire.decode(DocumentImagePreview.self, data: output)?.data, bytes)
        XCTAssertEqual(DocumentWire.decode(DocumentFaviconInput.self, data: encoded)?.data, bytes)
        XCTAssertEqual(DocumentWire.decode(DocumentImagePreview.self, data: (Data([0]) + output).dropFirst())?.data, bytes)
        var invalidFlag = encoded
        invalidFlag[32] = 2
        XCTAssertNil(DocumentWire.decode(DocumentFaviconInput.self, data: invalidFlag))
        var invalidWidth = output
        invalidWidth.replaceSubrange(8 ..< 12, with: [255, 255, 255, 255])
        XCTAssertNil(DocumentWire.decode(DocumentImagePreview.self, data: invalidWidth))
    }

    func testFaviconRequestBoundsAndPayloadIdentityIgnorePresentation() throws {
        let data = Data("%PDF-external".utf8)
        let small = DocumentFaviconInput(data: data, size: CGSize(width: 20, height: 20), scale: 2, allowSVG: true)
        let large = DocumentFaviconInput(data: data, size: CGSize(width: 40, height: 40), scale: 1, allowSVG: false)
        XCTAssertEqual(DocumentClient.nativeIdentityData(try XCTUnwrap(DocumentWire.encode(small)), kind: DocumentNativeKind.favicon.rawValue), data)
        XCTAssertEqual(DocumentClient.nativeIdentityData(try XCTUnwrap(DocumentWire.encode(large)), kind: DocumentNativeKind.favicon.rawValue), data)
        XCTAssertFalse(DocumentFaviconInput(data: data, size: CGSize(width: CGFloat.nan, height: 20), scale: 2, allowSVG: true).isValid)
        XCTAssertFalse(DocumentFaviconInput(data: data, size: CGSize(width: 8193, height: 20), scale: 2, allowSVG: true).isValid)
        XCTAssertFalse(DocumentFaviconInput(data: data, size: .zero, scale: .infinity, allowSVG: true).isValid)
    }

    func testPDFFaviconMatchesNativePixelsAndHasOnlyRasterOutput() throws {
        let data = try makeTestPDF(width: 120, height: 80) { context in
            context.setFillColor(NSColor.red.cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 120, height: 80))
        }
        let input = DocumentFaviconInput(data: data, size: CGSize(width: 20, height: 20), scale: 2, allowSVG: false)
        let preview = try XCTUnwrap(DocumentParser.renderFavicon(input))
        let native = try XCTUnwrap(NSImage(data: data))
        let expected = try XCTUnwrap(native.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertEqual(preview.size, native.size)
        XCTAssertEqual(preview.width, expected.width)
        XCTAssertEqual(preview.height, expected.height)
        XCTAssertNotNil(preview.makeImage())
        let wire = try XCTUnwrap(DocumentNativeParser.parse(data: XCTUnwrap(DocumentWire.encode(input)), kind: DocumentNativeKind.favicon.rawValue, surface: nil))
        let decoded = try XCTUnwrap(DocumentWire.decode(DocumentImagePreview.self, data: wire))
        XCTAssertEqual(decoded.data, preview.data)
    }

    func testLegacySVGFallbackKeepsRequestedSizeAndOnlyRasterPixels() throws {
        let svg = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"120\" height=\"80\"><rect width=\"120\" height=\"80\" fill=\"red\"/></svg>".utf8)
        let input = DocumentFaviconInput(data: svg, size: CGSize(width: 20, height: 20), scale: 2, allowSVG: true)
        let image = try XCTUnwrap(DocumentParser.renderFaviconSVG(input))
        XCTAssertEqual(image.size, input.size)
        XCTAssertNotNil(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertFalse(image.representations.contains { $0 is NSPDFImageRep })
    }

    func testMalformedFaviconFailsAndFollowingSVGRecovers() throws {
        XCTAssertNil(DocumentParser.renderFavicon(.init(data: Data("garbage".utf8), size: CGSize(width: 20, height: 20), scale: 2, allowSVG: true)))
        let svg = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"120\" height=\"80\"><rect width=\"120\" height=\"80\" fill=\"red\"/></svg>".utf8)
        let input = DocumentFaviconInput(data: svg, size: CGSize(width: 20, height: 20), scale: 2, allowSVG: true)
        let preview = try XCTUnwrap(DocumentParser.renderFavicon(input))
        XCTAssertEqual(preview.size, try XCTUnwrap(NSImage(data: svg)).size)
    }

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
        XCTAssertEqual(output.data, try normalizeRGBA(expected))
    }

    func testSizedImageIdentityOmitsSizeAndWireHints() throws {
        let bytes = Data("fatal icon PDF".utf8)
        for size in [CGSize(width: 60, height: 60), CGSize(width: 120, height: 120)] {
            let input = DocumentFaviconInput(data: bytes, size: size, scale: 1, allowSVG: false)
            XCTAssertEqual(DocumentClient.nativeIdentityData(try XCTUnwrap(DocumentWire.encode(input)), kind: 6), bytes)
        }
    }

    func testFaviconPreservesNativeColoursAndUncroppedDimensions() throws {
        let data = Data("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"800\" height=\"100\"><rect width=\"400\" height=\"100\" fill=\"red\"/><rect x=\"400\" width=\"400\" height=\"100\" fill=\"blue\"/></svg>".utf8)
        let original = try XCTUnwrap(NSImage(data: data))
        let image = try XCTUnwrap(original.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let expected = try XCTUnwrap(DocumentImagePreview(image: image, size: original.size))
        for scale: CGFloat in [1, 2] {
            let value = try XCTUnwrap(DocumentParser.renderFavicon(.init(data: data, size: CGSize(width: 32, height: 32), scale: scale, allowSVG: true)))
            XCTAssertEqual(value.size, original.size)
            XCTAssertEqual(value.width, image.width)
            XCTAssertEqual(value.height, image.height)
            XCTAssertEqual(value.data, expected.data)
            XCTAssertTrue(stride(from: 0, to: value.data.count - 3, by: 4).contains { value.data[$0] > 200 && value.data[$0 + 2] < 30 })
            XCTAssertTrue(stride(from: 0, to: value.data.count - 3, by: 4).contains { value.data[$0] < 30 && value.data[$0 + 2] > 200 })
        }
    }
}
