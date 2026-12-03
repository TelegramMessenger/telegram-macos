import XCTest
import AppKit
@testable import DocumentXPC

final class DocumentIngressPerformanceTests: XCTestCase {
    func testNaturalEncoderInitializesOnlyItsBoundedPixelRegion() throws {
        let metadata = DocumentPDFMetadata(text: "unaligned text!", pageCount: 2, pageSize: CGSize(width: 16, height: 8), renderedSize: CGSize(width: 16, height: 8))
        let pixels = Data((0 ..< 16 * 8 * 4).map { UInt8(truncatingIfNeeded: $0) })
        let data = try XCTUnwrap(DocumentNaturalWire.encode(metadata: metadata) { target in
            XCTAssertEqual(target.count, pixels.count)
            _ = pixels.copyBytes(to: target.bindMemory(to: UInt8.self))
            return true
        })
        let page = try XCTUnwrap(DocumentNaturalWire.decode(data))
        XCTAssertEqual(page.text, metadata.text)
        XCTAssertEqual(page.pageCount, metadata.pageCount)
        XCTAssertEqual(try XCTUnwrap(page.image.dataProvider?.data) as Data, pixels)
        XCTAssertEqual(data, DocumentNaturalWire.encode(metadata: metadata, pixels: pixels))
    }

    func testNaturalEncoderRejectsFailedAndOversizedInitialization() {
        let valid = DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 16, height: 8))
        XCTAssertNil(DocumentNaturalWire.encode(metadata: valid) { _ in false })
        XCTAssertNil(DocumentNaturalWire.encode(metadata: valid, pixels: Data([1])))
        let large = DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 8193, height: 8192))
        XCTAssertNil(DocumentNaturalWire.encode(metadata: large) { _ in XCTFail("Oversized pixels were allocated"); return true })
    }

    func testNaturalPixelContextSupportsEveryTextHeaderAlignment() throws {
        for length in 0 ..< 16 {
            let metadata = DocumentPDFMetadata(text: String(repeating: "A", count: length), pageCount: 1, pageSize: CGSize(width: 16, height: 8))
            let data = try XCTUnwrap(DocumentNaturalWire.encode(metadata: metadata) { bytes in
                guard let context = CGContext(data: bytes.baseAddress, width: 16, height: 8, bitsPerComponent: 8, bytesPerRow: 64, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return false }
                context.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
                context.fill(CGRect(x: 0, y: 0, width: 16, height: 8))
                return true
            })
            let page = try XCTUnwrap(DocumentNaturalWire.decode(data))
            XCTAssertEqual(page.text, metadata.text)
            let bytes = try XCTUnwrap(page.image.dataProvider?.data) as Data
            for offset in stride(from: 0, to: bytes.count, by: 4) {
                XCTAssertEqual(Array(bytes[offset ..< offset + 4]), [0, 0, 255, 255])
            }
        }
    }

    func testNaturalReplyRetainsPixelsAfterInputReleaseAndMutation() throws {
        let pixels = Data((0 ..< 80 * 40 * 4).map { UInt8(truncatingIfNeeded: $0) })
        let metadata = DocumentPDFMetadata(text: "hello", pageCount: 1, pageSize: CGSize(width: 80, height: 40), renderedSize: CGSize(width: 80, height: 40))
        var data = try XCTUnwrap(DocumentNaturalWire.encode(metadata: metadata, pixels: pixels))
        let page = try XCTUnwrap(autoreleasepool { DocumentNaturalWire.decode(data) })
        data.resetBytes(in: data.startIndex ..< data.endIndex)
        data = Data()
        XCTAssertEqual(page.text, "hello")
        XCTAssertEqual(try XCTUnwrap(page.image.dataProvider?.data) as Data, pixels)
    }

    func testNaturalReplySliceAndExactPixelBoundary() throws {
        let pixels = Data(repeating: 0x77, count: 16 * 8 * 4)
        let metadata = DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 16, height: 8), renderedSize: CGSize(width: 16, height: 8))
        let data = try XCTUnwrap(DocumentNaturalWire.encode(metadata: metadata, pixels: pixels))
        let padded = Data(repeating: 0xff, count: 64) + data
        let slice = padded.dropFirst(64)
        let image = try XCTUnwrap(DocumentNaturalWire.decode(slice)?.image)
        XCTAssertEqual(try XCTUnwrap(image.dataProvider?.data) as Data, pixels)
        XCTAssertNil(DocumentNaturalWire.decode(data.dropLast()))
        XCTAssertNil(DocumentNaturalWire.decode(data + Data([0])))
    }
}
