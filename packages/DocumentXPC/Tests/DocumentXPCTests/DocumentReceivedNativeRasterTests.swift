import XCTest
import AppKit
import CommonCrypto
import DocumentMessages
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentReceivedNativeRasterTests: XCTestCase {
    private let magic = Data([68, 79, 67, 82, 65, 83, 84, 1])

    private func envelope(_ image: CGImage, space: UInt32 = 0, fingerprint: Data? = nil) throws -> Data {
        let header = try XCTUnwrap(DocumentPDFWire.encode(DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: image.width, height: image.height))))
        var result = magic
        for value in [UInt32(header.count), UInt32(image.bitsPerComponent), UInt32(image.bitsPerPixel), image.bitmapInfo.rawValue, space] {
            result.append(contentsOf: (0 ..< 4).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) })
        }
        if let fingerprint { result.append(fingerprint) }
        result.append(header)
        result.append(try activePixels(image))
        return result
    }

    func testNativeHalfFloatAndDisplayProfilePreservePixelsWithoutConversion() throws {
        let device = try makeTestImage(width: 17, height: 11, half: true, bytesPerRow: 192) { context in
            context.setFillColor(CGColor(red: 0.714, green: 0.123, blue: 0.819, alpha: 0.718))
            context.fill(CGRect(x: 0, y: 0, width: 17, height: 11))
        }
        let actual = try XCTUnwrap(DocumentNaturalWire.decode(envelope(device)))
        XCTAssertEqual(actual.image.bitsPerComponent, 16)
        XCTAssertEqual(actual.image.bitsPerPixel, 64)
        XCTAssertEqual(actual.image.bitmapInfo, device.bitmapInfo)
        XCTAssertEqual(actual.image.colorSpace, device.colorSpace)
        XCTAssertEqual(try activePixels(actual.image), try activePixels(device))

        let displaySpace = try XCTUnwrap(CGDisplayCopyColorSpace(CGMainDisplayID()))
        let displayImage = try makeTestImage(width: 19, height: 13, space: displaySpace, half: true, bytesPerRow: 192) { context in
            context.setFillColor(CGColor(srgbRed: 0.73, green: 0.27, blue: 0.61, alpha: 0.71))
            context.fill(CGRect(x: 0, y: 0, width: 19, height: 13))
        }
        let reply = try XCTUnwrap(DocumentReceivedPDFWire.encode(metadata: DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 19, height: 13)), image: displayImage))
        let displayResult = try XCTUnwrap(DocumentNaturalWire.decode(reply))
        XCTAssertEqual(displayResult.image.colorSpace, displayImage.colorSpace)
        XCTAssertEqual(displayResult.image.bitmapInfo, displayImage.bitmapInfo)
        XCTAssertEqual(try activePixels(displayResult.image), try activePixels(displayImage))

        let pdf = try makeTestPDF(width: 403, height: 601) { context in
            context.setFillColor(CGColor(srgbRed: 0.4, green: 0.7, blue: 0.2, alpha: 0.6))
            context.fill(CGRect(x: 0, y: 0, width: 100, height: 100))
        }
        let pdfReply = try XCTUnwrap(DocumentParser.renderReceivedPDFPreviewReply(data: pdf))
        XCTAssertTrue(pdfReply.starts(with: magic))
        let expectedPDF = try XCTUnwrap(NSImage(data: pdf)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        let actualPDF = try XCTUnwrap(DocumentNaturalWire.decode(pdfReply))
        XCTAssertEqual(actualPDF.image.bitsPerComponent, expectedPDF.bitsPerComponent)
        XCTAssertEqual(actualPDF.image.bitmapInfo, expectedPDF.bitmapInfo)
        XCTAssertEqual(actualPDF.image.colorSpace, expectedPDF.colorSpace)
    }

    func testRawEnvelopeRejectsInvalidFormatsDisplayFingerprintsAndSlicesSafely() throws {
        let image = try makeTestImage(width: 3, height: 2, bytesPerRow: 64) { context in
            context.setFillColor(CGColor(red: 0.3, green: 0.6, blue: 0.8, alpha: 0.7))
            context.fill(CGRect(x: 0, y: 0, width: 3, height: 2))
        }
        let valid = try envelope(image)
        XCTAssertNotNil(DocumentNaturalWire.decode(valid))
        for (offset, value) in [(8, UInt32.max), (12, 32), (16, 128), (20, UInt32.max), (24, UInt32.max)] {
            var invalid = valid
            invalid.replaceSubrange(offset ..< offset + 4, with: (0 ..< 4).map { UInt8(truncatingIfNeeded: value >> (8 * $0)) })
            XCTAssertNil(DocumentNaturalWire.decode(invalid))
        }
        for size in [0, 7, 27, valid.count - 1] { XCTAssertNil(DocumentNaturalWire.decode(valid.prefix(size))) }
        XCTAssertNil(DocumentNaturalWire.decode(valid + Data([0])))

        var storage = Data(repeating: 0xff, count: 5) + valid
        let sliced = try XCTUnwrap(DocumentNaturalWire.decode(storage.dropFirst(5)))
        let pixels = try XCTUnwrap(sliced.image.dataProvider?.data) as Data
        storage.resetBytes(in: storage.startIndex ..< storage.endIndex)
        XCTAssertEqual(sliced.image.dataProvider?.data as Data?, pixels)
        XCTAssertNotEqual(pixels, Data(count: pixels.count))

        let space = try XCTUnwrap(CGDisplayCopyColorSpace(CGMainDisplayID()))
        let profile = try XCTUnwrap(space.copyICCData()) as Data
        var fingerprint = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        _ = CC_SHA256(Array(profile), CC_LONG(profile.count), &fingerprint)
        let half = try makeTestImage(width: 3, height: 2, space: space, half: true, bytesPerRow: 64)
        let trusted = try envelope(half, space: UInt32.max, fingerprint: Data(fingerprint))
        XCTAssertEqual(try XCTUnwrap(DocumentNaturalWire.decode(trusted)).image.colorSpace, space)
        for offset in [28, 43, 59] {
            var invalid = trusted
            invalid[offset] ^= 0xff
            XCTAssertNil(DocumentNaturalWire.decode(invalid))
        }
        XCTAssertNil(DocumentNaturalWire.decode(trusted.dropLast()))
        XCTAssertNil(DocumentNaturalWire.decode(trusted + Data([0])))
    }

    func testNativeWireDeclinesDecodeArraysAndPreservesSupportedColorSpaces() throws {
        let provider = try XCTUnwrap(CGDataProvider(data: Data(repeating: 97, count: 24) as CFData))
        let decodedImage = try XCTUnwrap(CGImage(width: 3, height: 2, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 12, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: [1, 0, 0, 1, 0, 1, 0, 1], shouldInterpolate: true, intent: .defaultIntent))
        XCTAssertNil(DocumentReceivedPDFWire.encode(metadata: DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 3, height: 2)), image: decodedImage))

        for space in [CGColorSpaceCreateDeviceRGB(), try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3)), try XCTUnwrap(CGColorSpace(name: CGColorSpace.extendedLinearSRGB))] {
            let image = try makeTestImage(width: 3, height: 2, space: space, half: true, bytesPerRow: 64) { context in
                context.setFillColor(CGColor(red: 0.62, green: 0.28, blue: 0.74, alpha: 0.71))
                context.fill(CGRect(x: 0, y: 0, width: 3, height: 2))
            }
            let actual: DocumentPDFPage = try autoreleasepool {
                let reply = try XCTUnwrap(DocumentReceivedPDFWire.encode(metadata: DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 3, height: 2)), image: image))
                return try XCTUnwrap(DocumentNaturalWire.decode(reply))
            }
            XCTAssertEqual(actual.image.colorSpace, image.colorSpace)
            XCTAssertEqual(actual.image.bytesPerRow, 24)
            XCTAssertEqual(try normalizeRGBA(actual.image), try normalizeRGBA(image))
        }
    }
}
