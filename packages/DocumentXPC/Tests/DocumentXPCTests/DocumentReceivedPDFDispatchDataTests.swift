import XCTest
import AppKit
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentReceivedPDFDispatchDataTests: XCTestCase {
    private func image(half: Bool, padding: Int = 0) throws -> CGImage {
        let width = 40, height = 30
        let pixelBytes = half ? 8 : 4
        let bytes = Data(repeating: 0x34, count: (width * pixelBytes + padding) * height)
        let provider = try XCTUnwrap(CGDataProvider(data: bytes as CFData))
        let info = CGImageAlphaInfo.premultipliedLast.rawValue | (half ? CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue : 0)
        return try XCTUnwrap(CGImage(width: width, height: height, bitsPerComponent: half ? 16 : 8, bitsPerPixel: pixelBytes * 8, bytesPerRow: width * pixelBytes + padding, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent))
    }

    func testCompactReplyUsesDispatchStorageWithoutCopyingNativePixels() throws {
        for half in [false, true] {
            let image = try image(half: half)
            let provider = try XCTUnwrap(image.dataProvider?.data)
            let metadata = DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 40, height: 30))
            let parts = try XCTUnwrap(DocumentParser.receivedPDFPreviewParts(metadata: metadata, image: image))
            XCTAssertEqual(NSStringFromClass(type(of: parts.pixels)), "OS_dispatch_data")
            XCTAssertEqual(parts.pixels.bytes, UnsafeRawPointer(try XCTUnwrap(CFDataGetBytePtr(provider))))
            XCTAssertEqual(parts.pixels.length, CFDataGetLength(provider))
            let page = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: parts.metadata, pixels: parts.pixels))
            XCTAssertEqual(try XCTUnwrap(page.image.dataProvider?.data) as Data, provider as Data)
            XCTAssertEqual(page.image.bitmapInfo, image.bitmapInfo)
            XCTAssertEqual(page.image.bitsPerComponent, image.bitsPerComponent)
        }
    }

    func testPaddedReplyDispatchStorageContainsOnlyActivePixels() throws {
        for half in [false, true] {
            let image = try image(half: half, padding: 16)
            let metadata = DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 40, height: 30))
            let parts = try XCTUnwrap(DocumentParser.receivedPDFPreviewParts(metadata: metadata, image: image))
            XCTAssertEqual(NSStringFromClass(type(of: parts.pixels)), "OS_dispatch_data")
            XCTAssertEqual(parts.pixels as Data, Data(repeating: 0x34, count: image.width * image.height * image.bitsPerPixel / 8))
            XCTAssertNotNil(DocumentReceivedPDFWire.decode(metadata: parts.metadata, pixels: parts.pixels))
        }
    }

    func testReceivedPDFParserAndSessionDeliverDispatchBackedPixels() throws {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 40, height: 30)
        let context = try XCTUnwrap(CGContext(consumer: XCTUnwrap(CGDataConsumer(data: data)), mediaBox: &box, nil))
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(srgbRed: 0.2, green: 0.4, blue: 0.7, alpha: 1))
        context.fill(box)
        context.endPDFPage()
        context.closePDF()
        let parts = try XCTUnwrap(DocumentParser.renderReceivedPDFPreviewParts(data: data as Data))
        XCTAssertEqual(NSStringFromClass(type(of: parts.pixels)), "OS_dispatch_data")
        #if DEBUG
        let marker = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        marker.initialize(to: 0)
        defer { marker.deinitialize(count: 1); marker.deallocate() }
        let session = DocumentSession(sandboxed: true)
        session.testMarker = marker
        let completed = expectation(description: "service dispatch pixels")
        session.renderReceivedPDFPreview(data as Data, request: 1) { metadata, pixels in
            XCTAssertFalse(Thread.isMainThread)
            XCTAssertEqual(pixels.map { NSStringFromClass(type(of: $0)) }, "OS_dispatch_data")
            XCTAssertNotNil(metadata.flatMap { metadata in pixels.flatMap { DocumentReceivedPDFWire.decode(metadata: metadata, pixels: $0) } })
            completed.fulfill()
        }
        wait(for: [completed], timeout: 2)
        #endif
    }

    func testDecodedImageRetainsDispatchStorageUntilImageRelease() throws {
        weak var storage: NSData?
        var page: DocumentPDFPage?
        try autoreleasepool {
            let image = try image(half: true)
            let metadata = DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 40, height: 30))
            let parts = try XCTUnwrap(DocumentParser.receivedPDFPreviewParts(metadata: metadata, image: image))
            storage = parts.pixels
            page = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: parts.metadata, pixels: parts.pixels))
        }
        XCTAssertNotNil(storage)
        try autoreleasepool {
            XCTAssertEqual(try XCTUnwrap(page?.image.dataProvider?.data) as Data, Data(repeating: 0x34, count: 40 * 30 * 8))
        }
        autoreleasepool { page = nil }
        XCTAssertNil(storage)
    }

    func testMalformedDispatchReplyRemainsRejected() throws {
        let image = try image(half: true)
        let metadata = DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 40, height: 30))
        let parts = try XCTUnwrap(DocumentParser.receivedPDFPreviewParts(metadata: metadata, image: image))
        XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: parts.metadata.dropLast(), pixels: parts.pixels))
        XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: parts.metadata, pixels: (parts.pixels as Data).dropLast()))
        let mutable = try XCTUnwrap(parts.pixels.mutableCopy() as? NSMutableData)
        let page = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: parts.metadata, pixels: mutable))
        memset(mutable.mutableBytes, 0, mutable.length)
        XCTAssertEqual(try XCTUnwrap(page.image.dataProvider?.data) as Data, parts.pixels as Data)
    }
}
