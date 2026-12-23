import AppKit
import BoundedMemory
import IOSurface
import XCTest
@testable import DocumentServer
@testable import DocumentXPC

final class DocumentReceivedPDFSurfaceTests: XCTestCase {
    private func metadata(_ image: CGImage) -> DocumentPDFMetadata { DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: image.width, height: image.height)) }
    private func encoded(_ image: CGImage) throws -> (metadata: Data, surface: IOSurface) { try XCTUnwrap(DocumentReceivedPDFWire.encodeSurface(metadata: metadata(image), image: image)) }

    private func specimen(width: Int = 401, height: Int = 603, space: CGColorSpace = CGColorSpaceCreateDeviceRGB(), half: Bool = true, bgra: Bool = false, bytesPerRow: Int? = nil) throws -> CGImage {
        try makeTestImage(width: width, height: height, space: space, bgra: bgra, half: half, bytesPerRow: bytesPerRow) { context in
            context.setFillColor(CGColor(srgbRed: 0.17, green: 0.43, blue: 0.79, alpha: 0.61))
            context.fillEllipse(in: CGRect(x: 2, y: 1, width: width - 4, height: height - 2))
        }
    }

    private func assertSame(_ actual: CGImage, _ expected: CGImage, line: UInt = #line) throws {
        XCTAssertEqual(actual.bitsPerComponent, expected.bitsPerComponent, line: line)
        XCTAssertEqual(actual.bitsPerPixel, expected.bitsPerPixel, line: line)
        XCTAssertEqual(actual.bitmapInfo, expected.bitmapInfo, line: line)
        XCTAssertEqual(actual.colorSpace, expected.colorSpace, line: line)
        XCTAssertEqual(try activePixels(actual), try activePixels(expected), line: line)
    }

    func testNativeFormatsAndColorSpacesKeepTheirPixels() throws {
        let display = CGDisplayCopyColorSpace(CGMainDisplayID())
        let named = try [CGColorSpace.sRGB, CGColorSpace.displayP3, CGColorSpace.extendedLinearSRGB].map { try XCTUnwrap(CGColorSpace(name: $0)) }
        for space in [CGColorSpaceCreateDeviceRGB(), display] + named {
            let source = try specimen(width: 17, height: 11, space: space, bytesPerRow: 192), parts = try encoded(source)
            XCTAssertLessThan(parts.metadata.count, 1024)
            XCTAssertTrue(DocumentReceivedPDFWire.accepts(metadata: parts.metadata, surface: parts.surface))
            try assertSame(XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: parts.metadata, surface: parts.surface)).image, source)
        }
        let source = try specimen(half: false, bgra: true), parts = try encoded(source)
        try assertSame(XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: parts.metadata, surface: parts.surface)).image, source)
        let provider = try XCTUnwrap(CGDataProvider(data: Data(repeating: 97, count: 24) as CFData))
        let inverted = try XCTUnwrap(CGImage(width: 3, height: 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 12, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: [1, 0, 1, 0, 1, 0, 0, 1], shouldInterpolate: false, intent: .defaultIntent))
        XCTAssertNil(DocumentReceivedPDFWire.encodeSurface(metadata: metadata(inverted), image: inverted))
    }

    func testARenderedPDFMatchesAppKitAndOtherColorSpacesFallBackToSRGB() throws {
        let data = try makeTestPDF(width: 401, height: 603) { context in
            context.setFillColor(CGColor(srgbRed: 0.1, green: 0.4, blue: 0.7, alpha: 0.7))
            context.fillEllipse(in: CGRect(x: 17, y: 31, width: 223, height: 407))
        }
        let source = try XCTUnwrap(NSImage(data: data)), parts = try XCTUnwrap(DocumentParser.renderReceivedPDFSurface(data: data))
        let page = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: parts.metadata, surface: parts.surface))
        XCTAssertEqual(page.imageSize, source.size)
        try assertSame(page.image, XCTUnwrap(source.cgImage(forProposedRect: nil, context: nil, hints: nil)))

        let adobe = try specimen(width: 8, height: 8, space: XCTUnwrap(CGColorSpace(name: CGColorSpace.adobeRGB1998)), half: false)
        let fallback = try XCTUnwrap(DocumentParser.receivedPDFSurface(metadata: metadata(adobe), image: adobe) { XCTFail("rejected") })
        let natural = try XCTUnwrap(DocumentNaturalWire.encode(metadata: metadata(adobe)) { DocumentParser.copyNaturalRaster(adobe, to: $0); return true }.flatMap(DocumentNaturalWire.decode))
        try assertSame(XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: fallback.metadata, surface: fallback.surface)).image, natural.image)
        var isRejected = false
        XCTAssertNil(DocumentParser.renderReceivedPDFSurface(data: Data("%PDF-broken".utf8)) { isRejected = true })
        XCTAssertTrue(isRejected)
    }

    func testAPageKeepsItsSurfaceAndForgedMetadataIsRefused() throws {
        weak var retained: IOSurface?
        var page: DocumentPDFPage?
        let source = try specimen(width: 8, height: 8, half: false)
        let parts = try autoreleasepool { () -> (metadata: Data, surface: IOSurface) in
            let parts = try encoded(source)
            retained = parts.surface
            page = DocumentReceivedPDFWire.decode(metadata: parts.metadata, surface: parts.surface)
            XCTAssertTrue(parts.surface.isInUse)
            return parts
        }
        XCTAssertNotNil(retained)
        XCTAssertEqual(try activePixels(XCTUnwrap(page?.image)), try activePixels(source))
        autoreleasepool { page = nil }
        XCTAssertFalse(parts.surface.isInUse)

        for (width, height, bgra) in [(9, 8, false), (8, 9, false), (8, 8, true)] {
            let other = try XCTUnwrap(DocumentLimits.makeSurface(width: width, height: height, bgra: bgra))
            XCTAssertFalse(DocumentReceivedPDFWire.accepts(metadata: parts.metadata, surface: other))
        }
        for count in 0 ..< parts.metadata.count { XCTAssertFalse(DocumentReceivedPDFWire.accepts(metadata: parts.metadata.prefix(count), surface: parts.surface)) }
        XCTAssertFalse(DocumentReceivedPDFWire.accepts(metadata: parts.metadata + Data([0]), surface: parts.surface))
        for (offset, value) in [(8, UInt32.max), (12, 32), (16, 128), (20, UInt32.max), (24, 100)] {
            var forged = parts.metadata
            forged.replaceSubrange(offset ..< offset + 4, with: (0 ..< 4).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) })
            XCTAssertFalse(DocumentReceivedPDFWire.accepts(metadata: forged, surface: parts.surface), "\(offset)")
            XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: forged, surface: parts.surface), "\(offset)")
        }
    }

    #if DEBUG
    func testADisplayProfileIsLookedUpOnceAndAChangeDropsThePageWithoutPoison() throws {
        let adobe = try XCTUnwrap(CGColorSpace(name: CGColorSpace.adobeRGB1998)), romm = try XCTUnwrap(CGColorSpace(name: CGColorSpace.rommrgb))
        let current = Locked(adobe), queries = Locked(0)
        DocumentReceivedPDFWire.testDisplayColorSpace = { queries.withLock { $0 += 1 }; return current.current }
        defer { DocumentReceivedPDFWire.testDisplayColorSpace = nil }
        let first = try encoded(specimen(width: 16, height: 12, space: adobe))
        for _ in 0 ..< 4 { XCTAssertEqual(DocumentReceivedPDFWire.decode(metadata: first.metadata, surface: first.surface)?.image.colorSpace, adobe) }
        XCTAssertEqual(queries.current, 1)
        current.withLock { $0 = romm }
        XCTAssertEqual(DocumentReceivedPDFWire.decode(metadata: first.metadata, surface: first.surface)?.image.colorSpace, adobe)
        XCTAssertEqual(queries.current, 1)
        let second = try encoded(specimen(width: 16, height: 12, space: romm))
        XCTAssertEqual(DocumentReceivedPDFWire.decode(metadata: second.metadata, surface: second.surface)?.image.colorSpace, romm)
        XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: first.metadata, surface: first.surface))

        let helper = FakeDocumentHelper { call, _, reply in reply(.message(DocumentReply.picture(call == 1 ? first.metadata : second.metadata, surface: call == 1 ? first.surface : second.surface))) }
        let client = helper.client()
        XCTAssertNil(awaitCallback { client.renderReceivedPDFPreview(data: Data("%PDF".utf8), completion: $0) } as DocumentPDFPage?)
        XCTAssertEqual((awaitCallback { client.renderReceivedPDFPreview(data: Data("%PDF".utf8), completion: $0) } as DocumentPDFPage?)?.image.colorSpace, romm)
        XCTAssertEqual(helper.calls, 2)
    }
    #endif
}
