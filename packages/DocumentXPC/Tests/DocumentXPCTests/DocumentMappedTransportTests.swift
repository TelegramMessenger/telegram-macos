import XCTest
import AppKit
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentMappedTransportTests: XCTestCase {
    func testMappedPDFFrameRejectsOffsetsLengthsTruncationAndSendsWholePages() throws {
        let parts = try XCTUnwrap(DocumentReceivedPDFWire.encodeParts(metadata: DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 128, height: 128)), image: try makeTestImage(width: 128, height: 128)))
        let pixels = try XCTUnwrap(DocumentMappedData(snapshot: parts.pixels))
        let metadata = try XCTUnwrap(DocumentReceivedPDFWire.mappedMetadata(parts.metadata, pixels: pixels))
        XCTAssertNotNil(DocumentReceivedPDFWire.decode(metadata: metadata, pixels: pixels.data))
        for offset in [UInt32(getpagesize()), UInt32.max] {
            var invalid = metadata
            invalid.replaceSubrange(8 ..< 12, with: (0 ..< 4).map { UInt8(truncatingIfNeeded: offset >> (8 * $0)) })
            XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: invalid, pixels: pixels.data))
            XCTAssertFalse(DocumentReceivedPDFWire.hasDisplayProfileMismatch(metadata: invalid, pixels: pixels.data))
        }
        XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: metadata.dropLast(), pixels: pixels.data))
        XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: metadata, pixels: Data((pixels.data as Data).dropLast()) as NSData))
        XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: metadata, pixels: ((pixels.data as Data) + Data(count: Int(getpagesize()))) as NSData))
        XCTAssertFalse(DocumentMappedData.isValid(pixels.data, offset: -1, count: pixels.count))
        XCTAssertFalse(DocumentMappedData.isValid(pixels.data, offset: 0, count: Int.max))

        #if DEBUG
        let data = try makeTestPDF(width: 800, height: 1200) { $0.setFillColor(CGColor(gray: 0.3, alpha: 1)); $0.fill(CGRect(x: 0, y: 0, width: 800, height: 1200)) }
        let expected = try XCTUnwrap(NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil)?.dataProvider?.data) as Data
        let session = try makeDebugSession()
        awaitCallback("mapped pages", timeout: 3) { done in
            session.renderReceivedPDFMappedPreview(data, request: 1) { metadata, pixels in
                XCTAssertFalse(Thread.isMainThread)
                if let pixels, let metadata {
                    XCTAssertEqual(Int(bitPattern: pixels.bytes) % Int(getpagesize()), 0)
                    XCTAssertEqual(pixels.length % Int(getpagesize()), 0)
                    XCTAssertEqual(DocumentReceivedPDFWire.decode(metadata: metadata, pixels: pixels)?.image.dataProvider?.data as Data?, expected)
                } else { XCTFail("Missing mapped reply") }
                done()
            }
        }
        #endif
    }

    func testVMSnapshotIsolationUnalignedPageClearingAndLifetime() throws {
        let length = 6000 * 3375 * 4
        let source = try XCTUnwrap(CFDataCreateMutable(nil, length))
        CFDataSetLength(source, length)
        let bytes = try XCTUnwrap(CFDataGetMutableBytePtr(source))
        memset(bytes, 0x37, length)
        let result = try XCTUnwrap(DocumentMappedData(snapshot: source))
        let snapshot = Data(referencing: result.data).dropFirst(result.offset)
        XCTAssertEqual(result.count, length)
        XCTAssertNotEqual(Int(bitPattern: result.data.bytes) + result.offset, Int(bitPattern: bytes))
        bytes[0] = 0x52; bytes[length - 1] = 0x72
        XCTAssertEqual(snapshot.first, 0x37)
        XCTAssertEqual(snapshot[snapshot.startIndex + length - 1], 0x37)

        let page = Int(getpagesize()), unalignedLen = page * 3 + 71
        let allocation = try XCTUnwrap(mmap(nil, page * 5, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0))
        XCTAssertNotEqual(allocation, MAP_FAILED)
        defer { munmap(allocation, page * 5) }
        memset(allocation, 0xa5, page * 5)
        let unaligned = try XCTUnwrap(DocumentMappedData(snapshot: NSData(bytesNoCopy: allocation.advanced(by: 37), length: unalignedLen, freeWhenDone: false) as CFData))
        let mapped = Data(referencing: unaligned.data)
        XCTAssertNotEqual(Int(bitPattern: unaligned.data.bytes) + unaligned.offset, Int(bitPattern: allocation) + 37)
        XCTAssertEqual(mapped[unaligned.offset ..< unaligned.offset + unalignedLen], Data(repeating: 0xa5, count: unalignedLen))
        XCTAssertEqual(mapped.prefix(unaligned.offset), Data(count: unaligned.offset))
        let tail = (page - ((unaligned.offset + unalignedLen) % page)) % page
        XCTAssertEqual(mapped.suffix(tail), Data(count: tail))
        XCTAssertEqual(Data(bytes: allocation, count: page * 5), Data(repeating: 0xa5, count: page * 5))

        let retainedLen = page * 4 + 71
        let retained: DocumentMappedData = try autoreleasepool {
            let s = try XCTUnwrap(CFDataCreateMutable(nil, retainedLen))
            CFDataSetLength(s, retainedLen)
            memset(try XCTUnwrap(CFDataGetMutableBytePtr(s)), 0x63, retainedLen)
            return try XCTUnwrap(DocumentMappedData(snapshot: s))
        }
        XCTAssertEqual(Data(bytes: retained.data.bytes.advanced(by: retained.offset), count: retained.count), Data(repeating: 0x63, count: retainedLen))
    }

    func testMappedPDFHalfFloatDisplayProfilesAndImmutablePageRetention() throws {
        for half in [false, true] {
            let width = 800, height = 1200
            let image = try makeTestImage(width: width, height: height, space: CGDisplayCopyColorSpace(CGMainDisplayID()), bgra: !half, half: half) { context in
                context.setFillColor(CGColor(srgbRed: 0.3, green: 0.6, blue: 0.8, alpha: 0.5))
                context.fill(CGRect(x: 0, y: 0, width: width, height: height / 2))
            }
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
            if frame.count > 72, frame[36 ..< 40].allSatisfy({ $0 == 0xff }) {
                var changed = frame; changed[40] ^= 0xff
                XCTAssertTrue(DocumentReceivedPDFWire.hasDisplayProfileMismatch(metadata: changed, pixels: mapped.data))
                XCTAssertNil(DocumentReceivedPDFWire.decode(metadata: changed, pixels: mapped.data))
            }
        }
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
