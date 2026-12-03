import XCTest
import AppKit
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentMappedTransportTests: XCTestCase {
    func testStandaloneStagesMeasureMappedProductionReply() throws {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0 ..< 5 { root.deleteLastPathComponent() }
        let source = try String(contentsOf: root.appendingPathComponent("tools/tests/docs-lab/Sources/DocsLabStages/main.swift"))
        XCTAssertTrue(source.contains("mapped_received_render_decode"))
        XCTAssertTrue(source.contains("DocumentParser.renderReceivedPDFMappedPreviewParts(data: data)"))
    }

    func testMappedPDFFrameRejectsOffsetsLengthsAndTruncation() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 128, height: 128, bitsPerComponent: 8, bytesPerRow: 512, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        let parts = try XCTUnwrap(DocumentReceivedPDFWire.encodeParts(metadata: DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 128, height: 128)), image: image))
        let pixels = try XCTUnwrap(DocumentMappedData(snapshot: parts.pixels))
        let metadata = try XCTUnwrap(DocumentReceivedPDFWire.mappedMetadata(parts.metadata, pixels: pixels))
        XCTAssertNotNil(DocumentReceivedPDFWire.decode(metadata: metadata, pixels: pixels.data))
        for offset in [UInt32(getpagesize()), UInt32.max] {
            var invalid = metadata
            invalid.withUnsafeMutableBytes { $0.storeBytes(of: offset.littleEndian, toByteOffset: 8, as: UInt32.self) }
            XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: invalid, pixels: pixels.data))
            XCTAssertFalse(DocumentReceivedPDFWire.hasDisplayProfileMismatch(metadata: invalid, pixels: pixels.data))
        }
        XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: metadata.dropLast(), pixels: pixels.data))
        XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: metadata, pixels: Data((pixels.data as Data).dropLast())))
        XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: metadata, pixels: (pixels.data as Data) + Data(count: Int(getpagesize()))))
        XCTAssertFalse(DocumentMappedData.isValid(pixels.data, offset: -1, count: pixels.count))
        XCTAssertFalse(DocumentMappedData.isValid(pixels.data, offset: 0, count: Int.max))
    }

    func testMappedPDFSessionSendsWholePagesForUnalignedNativeRaster() throws {
        #if DEBUG
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 800, height: 1200)
        let context = try XCTUnwrap(CGContext(consumer: XCTUnwrap(CGDataConsumer(data: data)), mediaBox: &box, nil))
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(gray: 0.3, alpha: 1))
        context.fill(box)
        context.endPDFPage()
        context.closePDF()
        let baseline = try XCTUnwrap(NSImage(data: data as Data)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let expected = try XCTUnwrap(baseline.dataProvider?.data) as Data
        let marker = UnsafeMutablePointer<UInt32>.allocate(capacity: 1)
        marker.initialize(to: 0)
        defer { marker.deinitialize(count: 1); marker.deallocate() }
        let session = DocumentSession(sandboxed: true)
        session.testMarker = marker
        let completed = expectation(description: "mapped pages")
        session.renderReceivedPDFMappedPreview(data as Data, request: 1) { metadata, pixels in
            XCTAssertFalse(Thread.isMainThread)
            if let pixels, let metadata {
                XCTAssertEqual(Int(bitPattern: pixels.bytes) % Int(getpagesize()), 0)
                XCTAssertEqual(pixels.length % Int(getpagesize()), 0)
                XCTAssertEqual(DocumentReceivedPDFWire.decode(metadata: metadata, pixels: pixels)?.image.dataProvider?.data as Data?, expected)
            } else { XCTFail("Missing mapped reply") }
            completed.fulfill()
        }
        wait(for: [completed], timeout: 3)
        #endif
    }

    func testLargeRasterUsesAnIndependentVMSnapshot() throws {
        let length = 6000 * 3375 * 4
        let source = try XCTUnwrap(CFDataCreateMutable(nil, length))
        CFDataSetLength(source, length)
        let bytes = try XCTUnwrap(CFDataGetMutableBytePtr(source))
        memset(bytes, 0x37, length)
        let result = try XCTUnwrap(DocumentMappedData(snapshot: source))
        let snapshot = result.data.bytes.advanced(by: result.offset).assumingMemoryBound(to: UInt8.self)
        XCTAssertEqual(result.count, length)
        XCTAssertNotEqual(snapshot, UnsafePointer(bytes))
        bytes[0] = 0x52
        bytes[length - 1] = 0x72
        XCTAssertEqual(snapshot[0], 0x37)
        XCTAssertEqual(snapshot[length - 1], 0x37)
    }

    func testUnalignedSnapshotClearsPageEdgesWithoutChangingSource() throws {
        let page = Int(getpagesize())
        let length = page * 3 + 71
        let allocation = try XCTUnwrap(mmap(nil, page * 5, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0))
        XCTAssertNotEqual(allocation, MAP_FAILED)
        defer { munmap(allocation, page * 5) }
        memset(allocation, 0xa5, page * 5)
        let source = try XCTUnwrap(CFDataCreateWithBytesNoCopy(nil, allocation.advanced(by: 37).assumingMemoryBound(to: UInt8.self), length, kCFAllocatorNull))
        let result = try XCTUnwrap(DocumentMappedData(snapshot: source))
        let bytes = result.data.bytes.advanced(by: result.offset).assumingMemoryBound(to: UInt8.self)
        guard UnsafeRawPointer(bytes) != allocation.advanced(by: 37) else { XCTFail("Snapshot still borrows source pages"); return }
        XCTAssertEqual(Data(bytes: bytes, count: length), Data(repeating: 0xa5, count: length))
        let offset = Int(bitPattern: bytes) % page
        XCTAssertEqual(Data(bytes: bytes.advanced(by: -offset), count: offset), Data(count: offset))
        let tail = (page - ((offset + length) % page)) % page
        XCTAssertEqual(Data(bytes: bytes.advanced(by: length), count: tail), Data(count: tail))
        XCTAssertEqual(Data(bytes: allocation, count: page * 5), Data(repeating: 0xa5, count: page * 5))
    }

    func testMappedSnapshotSurvivesSourceRelease() throws {
        let length = Int(getpagesize()) * 4 + 71
        let result: DocumentMappedData = try autoreleasepool {
            let source = try XCTUnwrap(CFDataCreateMutable(nil, length))
            CFDataSetLength(source, length)
            memset(try XCTUnwrap(CFDataGetMutableBytePtr(source)), 0x63, length)
            return try XCTUnwrap(DocumentMappedData(snapshot: source))
        }
        XCTAssertEqual(Data(bytes: result.data.bytes.advanced(by: result.offset), count: result.count), Data(repeating: 0x63, count: length))
    }

    func testMappedPDFReplyKeepsHalfFloatAndDisplayProfilePixels() throws {
        for half in [false, true] {
            let width = 800, height = 1200, row = width * (half ? 8 : 4)
            let info = half ? CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue : CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            let space = CGDisplayCopyColorSpace(CGMainDisplayID())
            let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: half ? 16 : 8, bytesPerRow: row, space: space, bitmapInfo: info))
            context.setFillColor(CGColor(srgbRed: 0.3, green: 0.6, blue: 0.8, alpha: 0.5))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height / 2))
            let image = try XCTUnwrap(context.makeImage())
            let expected = try XCTUnwrap(image.dataProvider?.data)
            let metadata = DocumentPDFMetadata(text: "", pageCount: 2, pageSize: CGSize(width: 400, height: 600), renderedSize: CGSize(width: width, height: height), imageSize: CGSize(width: 400, height: 600))
            let parts = try XCTUnwrap(DocumentReceivedPDFWire.encodeParts(metadata: metadata, image: image))
            let mapped = try XCTUnwrap(DocumentMappedData(snapshot: parts.pixels))
            let frame = try XCTUnwrap(DocumentReceivedPDFWire.mappedMetadata(parts.metadata, pixels: mapped))
            let page = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: frame, pixels: mapped.data))
            XCTAssertEqual(try XCTUnwrap(page.image.dataProvider?.data) as Data, expected as Data)
            XCTAssertEqual(page.image.colorSpace, image.colorSpace)
            XCTAssertEqual(page.image.bitmapInfo, image.bitmapInfo)
            XCTAssertEqual(page.imageSize, metadata.imageSize)
            XCTAssertEqual(page.pageCount, 2)
            if frame.count > 12 + 28 + 32, frame[12 + 24 ..< 12 + 28].allSatisfy({ $0 == 0xff }) {
                var changed = frame
                changed[12 + 28] ^= 0xff
                XCTAssertTrue(DocumentReceivedPDFWire.hasDisplayProfileMismatch(metadata: changed, pixels: mapped.data))
                XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: changed, pixels: mapped.data))
            }
        }
    }

    func testMappedPDFImageRetainsImmutablePagesAfterReplyRelease() throws {
        weak var storage: NSData?
        var page: DocumentPDFPage?
        let expected = Data(repeating: 0x37, count: 512 * 128)
        try autoreleasepool {
            let provider = try XCTUnwrap(CGDataProvider(data: expected as CFData))
            let image = try XCTUnwrap(CGImage(width: 128, height: 128, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 512, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent))
            let parts = try XCTUnwrap(DocumentReceivedPDFWire.encodeParts(metadata: DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 128, height: 128)), image: image))
            let mapped = try XCTUnwrap(DocumentMappedData(snapshot: parts.pixels))
            let metadata = try XCTUnwrap(DocumentReceivedPDFWire.mappedMetadata(parts.metadata, pixels: mapped))
            storage = mapped.data
            page = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: metadata, pixels: mapped.data))
            let mutable = try XCTUnwrap(mapped.data.mutableCopy() as? NSMutableData)
            let copied = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: metadata, pixels: mutable))
            memset(mutable.mutableBytes, 0, mutable.length)
            XCTAssertEqual(copied.image.dataProvider?.data as Data?, expected)
        }
        XCTAssertNotNil(storage)
        XCTAssertEqual(page?.image.dataProvider?.data as Data?, expected)
        autoreleasepool { page = nil }
        XCTAssertNil(storage)
    }
}
