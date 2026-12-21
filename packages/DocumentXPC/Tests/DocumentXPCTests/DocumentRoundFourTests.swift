import XCTest
import AppKit
import Svg
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentRoundFourTests: XCTestCase {
    let svg = Data("<?xml version=\"1.0\"?><svg xmlns=\"http://www.w3.org/2000/svg\" width=\"40\" height=\"80\"><rect width=\"40\" height=\"80\" fill=\"#bf6831\"/><g id=\"GiftPatterns\"><rect x=\"5\" y=\"6\" width=\"10\" height=\"12\" fill=\"#ff00ff\"/></g></svg>".utf8)

    func testNaturalReplyPixelsResolutionSessionAndDiagnostics() throws {
        let pdf = try makeTestPDF(width: 40, height: 80) { $0.setFillColor(NSColor.red.withAlphaComponent(0.4).cgColor); $0.fill(CGRect(x: 0, y: 0, width: 40, height: 80)) }
        for data in [pdf, svg] {
            let expected = try XCTUnwrap(NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
            let reply = try XCTUnwrap(DocumentParser.renderNaturalReply(data: data, page: 0, includeText: false))
            let decoded = try XCTUnwrap(DocumentNaturalWire.decode(reply))
            XCTAssertEqual(try normalizeRGBA(decoded.image), try normalizeRGBA(expected))
            XCTAssertNotNil(DocumentNaturalWire.decode((Data([0]) + reply).dropFirst()))
            XCTAssertEqual(decoded.imageSize, CGSize(width: 40, height: 80))
            for end in [0, 4, reply.count - 1] { XCTAssertNil(DocumentNaturalWire.decode(reply.prefix(end))) }
            XCTAssertNil(DocumentNaturalWire.decode(reply + Data([0])))
        }

        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 80, pixelsHigh: 120, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 320, bitsPerPixel: 32))
        bitmap.size = CGSize(width: 40, height: 60)
        memset(try XCTUnwrap(bitmap.bitmapData), 128, 320 * 120)
        let tiff = try XCTUnwrap(bitmap.representation(using: .tiff, properties: [:]))
        let native = try XCTUnwrap(NSImage(data: tiff))
        let expectedBitmap = try XCTUnwrap(native.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let actualBitmap = try XCTUnwrap(DocumentNaturalWire.decode(try XCTUnwrap(DocumentParser.renderNaturalReply(data: tiff, page: 0, includeText: false))))
        XCTAssertEqual([actualBitmap.image.width, actualBitmap.image.height], [expectedBitmap.width, expectedBitmap.height])
        XCTAssertEqual(actualBitmap.imageSize, native.size)

        #if DEBUG
        let session = try makeDebugSession()
        awaitCallback("natural pixel reply", timeout: 3) { done in
            session.renderPDFNatural(svg, request: 1, page: 0, includeText: false) { bytes, surface in
                XCTAssertNil(surface)
                XCTAssertNotNil(bytes.flatMap(DocumentNaturalWire.decode))
                done()
            }
        }
        #endif

        let privateBytes = Data("private received document bytes".utf8)
        let failure = try XCTUnwrap(DocumentParser.renderNaturalReply(data: privateBytes, page: 0, includeText: false))
        XCTAssertEqual(DocumentNaturalWire.diagnostic(failure), "image import")
        XCTAssertNil(DocumentNaturalWire.decode(failure))
        XCTAssertNil(failure.range(of: privateBytes))
        XCTAssertEqual(DocumentNaturalWire.diagnostic(DocumentNaturalWire.failure("pixel dimensions")), "pixel dimensions")
        XCTAssertNil(DocumentNaturalWire.diagnostic(Data()))
        XCTAssertNil(DocumentNaturalWire.diagnostic(DocumentNaturalWire.failure("dimensions") + Data(repeating: 65, count: 512)))
        XCTAssertNil(DocumentNaturalWire.diagnostic(Data([68, 79, 67, 70, 65, 73, 76, 0, 255])))
    }

    func testSVGWallpaperParityBinaryWireAndPoisonIdentity() throws {
        let size = CGSize(width: 40, height: 80)
        let expected = try XCTUnwrap(drawSvgImageNano(svg, size, [])?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let result = try XCTUnwrap(DocumentParser.wallpaperSVG(.init(data: svg, size: size, pattern: nil, render: true)))
        let wire = try XCTUnwrap(DocumentWire.decode(DocumentWallpaperResult.self, data: DocumentWire.encode(result)))
        XCTAssertTrue(wire.isValid)
        XCTAssertEqual(try normalizeRGBA(XCTUnwrap(wire.image?.makeImage())), try normalizeRGBA(expected))
        let expectedData = try JSONSerialization.data(withJSONObject: try XCTUnwrap(svgSlotsDataFromSVG(svg, size)), options: [.sortedKeys])
        let metadataOnly = try XCTUnwrap(DocumentParser.wallpaperSVG(.init(data: svg, size: size, pattern: nil, render: false)))
        let actualSlots = try JSONSerialization.jsonObject(with: XCTUnwrap(metadataOnly.metadata?.jsonData()))
        XCTAssertEqual(try JSONSerialization.data(withJSONObject: actualSlots, options: [.sortedKeys]), expectedData)
        XCTAssertNil(metadataOnly.image); XCTAssertNotNil(metadataOnly.metadata)

        let preview = DocumentImagePreview(data: Data(repeating: 64, count: 400 * 800 * 4), width: 400, height: 800, size: CGSize(width: 400, height: 800))
        let encoded = try XCTUnwrap(DocumentWire.encode(DocumentWallpaperInput(data: svg, size: preview.size, pattern: preview, render: true)))
        XCTAssertLessThan(encoded.count, svg.count + preview.data.count + 256)
        XCTAssertEqual(DocumentWire.decode(DocumentWallpaperInput.self, data: encoded)?.pattern?.data, preview.data)
        let encodedResult = try XCTUnwrap(DocumentWire.encode(DocumentWallpaperResult(image: preview, metadata: nil)))
        XCTAssertLessThan(encodedResult.count, preview.data.count + 128)
        for bad in [encodedResult.dropLast(), encodedResult + Data([0]), Data([0])] { XCTAssertNil(DocumentWire.decode(DocumentWallpaperResult.self, data: bad)) }

        for render in [true, false] {
            let bytes = try XCTUnwrap(DocumentWire.encode(DocumentWallpaperInput(data: svg, size: CGSize(width: render ? 40 : 400, height: 80), pattern: nil, render: render)))
            XCTAssertEqual(DocumentClient.nativeIdentityData(bytes, kind: 5), svg)
        }
        XCTAssertFalse(DocumentWallpaperInput(data: svg, size: CGSize(width: CGFloat.nan, height: 80), pattern: nil, render: true).isValid)
        XCTAssertFalse(DocumentWallpaperInput(data: svg, size: CGSize(width: 8193, height: 80), pattern: nil, render: true).isValid)
    }
}
