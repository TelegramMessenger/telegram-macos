import XCTest
import AppKit
@testable import DocumentServer
@testable import DocumentXPC

final class DocumentIngressPerformanceTests: XCTestCase {
    func testNaturalEncoderInitializesOnlyItsBoundedPixelRegion() throws {
        let metadata = DocumentPDFMetadata(text: "unaligned text!", pageCount: 2, pageSize: CGSize(width: 16, height: 8), renderedSize: CGSize(width: 16, height: 8))
        let pixels = Data((0 ..< 16 * 8 * 4).map { UInt8(truncatingIfNeeded: $0) })
        let data = try XCTUnwrap(DocumentNaturalWire.encode(metadata: metadata, image: image(pixels, width: 16, height: 8, bytesPerRow: 64)))
        let page = try XCTUnwrap(DocumentNaturalWire.decode(data))
        XCTAssertEqual(page.pageCount, metadata.pageCount)
        XCTAssertEqual(try XCTUnwrap(page.image.dataProvider?.data) as Data, pixels)
    }

    func testNaturalEncoderCompactsPaddedRowsAndRejectsMismatchedImages() throws {
        let metadata = DocumentPDFMetadata(text: "padded", pageCount: 1, pageSize: CGSize(width: 5, height: 3), renderedSize: CGSize(width: 5, height: 3))
        let padded = Data((0 ..< 3 * 32).map { UInt8(truncatingIfNeeded: $0 * 7 + 1) })
        var packed = Data()
        for y in 0 ..< 3 { packed.append(padded[y * 32 ..< y * 32 + 20]) }
        let data = try XCTUnwrap(DocumentNaturalWire.encode(metadata: metadata, image: image(padded, width: 5, height: 3, bytesPerRow: 32)))
        XCTAssertEqual(try XCTUnwrap(DocumentNaturalWire.decode(data)?.image.dataProvider?.data) as Data, packed)
        XCTAssertNil(DocumentNaturalWire.encode(metadata: metadata, image: image(Data(count: 4 * 3 * 16), width: 4, height: 3, bytesPerRow: 16)))
        XCTAssertNil(DocumentNaturalWire.encode(metadata: metadata, image: image(Data(count: 5 * 4 * 20), width: 5, height: 4, bytesPerRow: 20)))
        var rows = Data()
        XCTAssertTrue(DocumentPixelBytes.appendRows(of: image(padded, width: 5, height: 3, bytesPerRow: 32), rowBytes: 20, to: &rows))
        XCTAssertEqual(rows, packed)
        XCTAssertFalse(DocumentPixelBytes.appendRows(of: image(padded, width: 5, height: 3, bytesPerRow: 32), rowBytes: 33, to: &rows))
        XCTAssertFalse(DocumentPixelBytes.appendRows(of: image(padded, width: 5, height: 3, bytesPerRow: 32), rowBytes: 0, to: &rows))
        XCTAssertEqual(rows, packed)
    }

    private func image(_ pixels: Data, width: Int, height: Int, bytesPerRow: Int) -> CGImage {
        CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: bytesPerRow, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                provider: CGDataProvider(data: pixels as CFData)!, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    func testNaturalPixelsConvertBehindEveryTextHeaderAlignment() throws {
        let red = CGContext(data: nil, width: 16, height: 8, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        red.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
        red.fill(CGRect(x: 0, y: 0, width: 16, height: 8))
        for length in 0 ..< 16 {
            let metadata = DocumentPDFMetadata(text: String(repeating: "A", count: length), pageCount: 1, pageSize: CGSize(width: 16, height: 8))
            let data = try XCTUnwrap(DocumentNaturalWire.encode(metadata: metadata, image: XCTUnwrap(red.makeImage())))
            let page = try XCTUnwrap(DocumentNaturalWire.decode(data))
            let bytes = try XCTUnwrap(page.image.dataProvider?.data) as Data
            for offset in stride(from: 0, to: bytes.count, by: 4) {
                XCTAssertEqual(Array(bytes[offset ..< offset + 4]), [0, 0, 255, 255])
            }
        }
    }

    func testNaturalReplyRetainsPixelsAfterInputReleaseAndMutation() throws {
        let pixels = Data((0 ..< 80 * 40 * 4).map { UInt8(truncatingIfNeeded: $0) })
        let metadata = DocumentPDFMetadata(text: "hello", pageCount: 1, pageSize: CGSize(width: 80, height: 40), renderedSize: CGSize(width: 80, height: 40))
        var data = try XCTUnwrap(DocumentNaturalWire.encode(metadata: metadata, image: image(pixels, width: 80, height: 40, bytesPerRow: 80 * 4)))
        let page = try XCTUnwrap(autoreleasepool { DocumentNaturalWire.decode(data) })
        data.resetBytes(in: data.startIndex ..< data.endIndex)
        data = Data()
        XCTAssertEqual(try XCTUnwrap(page.image.dataProvider?.data) as Data, pixels)
    }

    func testNaturalReplySliceAndExactPixelBoundary() throws {
        let pixels = Data(repeating: 0x77, count: 16 * 8 * 4)
        let metadata = DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 16, height: 8), renderedSize: CGSize(width: 16, height: 8))
        let data = try XCTUnwrap(DocumentNaturalWire.encode(metadata: metadata, image: image(pixels, width: 16, height: 8, bytesPerRow: 16 * 4)))
        let padded = Data(repeating: 0xff, count: 64) + data
        let slice = padded.dropFirst(64)
        let image = try XCTUnwrap(DocumentNaturalWire.decode(slice)?.image)
        XCTAssertEqual(try XCTUnwrap(image.dataProvider?.data) as Data, pixels)
        XCTAssertNil(DocumentNaturalWire.decode(data.dropLast()))
        XCTAssertNil(DocumentNaturalWire.decode(data + Data([0])))
    }
}
