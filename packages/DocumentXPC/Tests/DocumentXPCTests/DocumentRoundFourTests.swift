import XCTest
import AppKit
import Svg
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentRoundFourTests: XCTestCase {
    let svg = Data("<?xml version=\"1.0\"?><svg xmlns=\"http://www.w3.org/2000/svg\" width=\"40\" height=\"80\"><rect width=\"40\" height=\"80\" fill=\"#bf6831\"/><g id=\"GiftPatterns\"><rect x=\"5\" y=\"6\" width=\"10\" height=\"12\" fill=\"#ff00ff\"/></g></svg>".utf8)

    func pixels(_ image: CGImage) throws -> Data {
        let context = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Data(bytes: try XCTUnwrap(context.data), count: context.bytesPerRow * context.height)
    }

    func testNaturalReplyWorksWithoutIOSurfaceAndMatchesNativePixels() throws {
        let pdf = NSMutableData()
        var bounds = CGRect(x: 0, y: 0, width: 40, height: 80)
        let context = try XCTUnwrap(CGContext(consumer: XCTUnwrap(CGDataConsumer(data: pdf)), mediaBox: &bounds, nil))
        context.beginPDFPage(nil)
        context.setFillColor(NSColor.red.withAlphaComponent(0.4).cgColor)
        context.fill(bounds)
        context.endPDFPage()
        context.closePDF()
        for data in [pdf as Data, svg] {
            let expected = try XCTUnwrap(NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
            let reply = try XCTUnwrap(DocumentParser.renderNaturalReply(data: data, page: 0, includeText: false))
            let decoded = try XCTUnwrap(DocumentNaturalWire.decode(reply))
            XCTAssertEqual(try pixels(decoded.image), try pixels(expected))
            XCTAssertNotNil(DocumentNaturalWire.decode((Data([0]) + reply).dropFirst()))
            XCTAssertEqual(decoded.imageSize, CGSize(width: 40, height: 80))
            for end in [0, 4, reply.count - 1] { XCTAssertNil(DocumentNaturalWire.decode(reply.prefix(end))) }
            XCTAssertNil(DocumentNaturalWire.decode(reply + Data([0])))
        }
    }

    func testSVGPatternAndGiftMetadataMatchOriginalParsers() throws {
        let size = CGSize(width: 40, height: 80)
        let expected = try XCTUnwrap(drawSvgImageNano(svg, size, [])?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let input = DocumentWallpaperInput(data: svg, size: size, pattern: nil, render: true)
        let result = try XCTUnwrap(DocumentParser.wallpaperSVG(input))
        let wire = try XCTUnwrap(DocumentWire.decode(DocumentWallpaperResult.self, data: DocumentWire.encode(result)))
        XCTAssertTrue(wire.isValid)
        XCTAssertEqual(try pixels(XCTUnwrap(wire.image?.makeImage())), try pixels(expected))
        let expectedSlots = try XCTUnwrap(svgSlotsDataFromSVG(svg, size))
        let expectedData = try JSONSerialization.data(withJSONObject: expectedSlots, options: [.sortedKeys])
        let metadataOnly = try XCTUnwrap(DocumentParser.wallpaperSVG(.init(data: svg, size: size, pattern: nil, render: false)))
        let actualSlots = try JSONSerialization.jsonObject(with: XCTUnwrap(metadataOnly.metadata?.jsonData()))
        XCTAssertEqual(try JSONSerialization.data(withJSONObject: actualSlots, options: [.sortedKeys]), expectedData)
        XCTAssertNil(metadataOnly.image)
        XCTAssertNotNil(metadataOnly.metadata)
    }

    func testNaturalSessionReturnsPixelsWithoutAllocatingASurface() throws {
        #if DEBUG
        let session = DocumentSession(sandboxed: true)
        let marker = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        marker.initialize(to: DocumentLimits.boardSlotIdle)
        defer { marker.deinitialize(count: 1); marker.deallocate() }
        session.testMarker = marker
        let done = expectation(description: "natural pixel reply")
        session.renderPDFNatural(svg, request: 1, page: 0, includeText: false) { bytes, surface in
            XCTAssertNil(surface)
            XCTAssertNotNil(bytes.flatMap(DocumentNaturalWire.decode))
            done.fulfill()
        }
        wait(for: [done], timeout: 3)
        #else
        throw XCTSkip("Debug session marker required")
        #endif
    }

    func testSVGWireKeepsPixelsBinaryAndRejectsMalformedReplies() throws {
        let preview = DocumentImagePreview(data: Data(repeating: 64, count: 400 * 800 * 4), width: 400, height: 800, size: CGSize(width: 400, height: 800))
        let input = DocumentWallpaperInput(data: svg, size: preview.size, pattern: preview, render: true)
        let encoded = try XCTUnwrap(DocumentWire.encode(input))
        XCTAssertLessThan(encoded.count, svg.count + preview.data.count + 256)
        XCTAssertEqual(DocumentWire.decode(DocumentWallpaperInput.self, data: encoded)?.pattern?.data, preview.data)
        let result = try XCTUnwrap(DocumentWire.encode(DocumentWallpaperResult(image: preview, metadata: nil)))
        XCTAssertLessThan(result.count, preview.data.count + 128)
        for bad in [result.dropLast(), result + Data([0]), Data([0])] { XCTAssertNil(DocumentWire.decode(DocumentWallpaperResult.self, data: bad)) }
    }

    func testSVGPoisonIdentityIgnoresRenderSizeAndPatternMetadataRoute() throws {
        for render in [true, false] {
            let input = DocumentWallpaperInput(data: svg, size: CGSize(width: render ? 40 : 400, height: 80), pattern: nil, render: render)
            let bytes = try XCTUnwrap(DocumentWire.encode(input))
            XCTAssertEqual(DocumentClient.nativeIdentityData(bytes, kind: 5), svg)
        }
        XCTAssertFalse(DocumentWallpaperInput(data: svg, size: CGSize(width: CGFloat.nan, height: 80), pattern: nil, render: true).isValid)
        XCTAssertFalse(DocumentWallpaperInput(data: svg, size: CGSize(width: 8193, height: 80), pattern: nil, render: true).isValid)
    }
}
