import XCTest
import AppKit
import CommonCrypto
@testable import DocumentXPC

final class DocumentReceivedDisplayRasterTests: XCTestCase {
    func testReceivedDisplayProfileUsesNativeHalfFloatRasterWithoutConversion() throws {
        let space = try XCTUnwrap(CGDisplayCopyColorSpace(CGMainDisplayID()))
        let context = try XCTUnwrap(CGContext(data: nil, width: 19, height: 13, bitsPerComponent: 16, bytesPerRow: 192, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue))
        context.setFillColor(CGColor(srgbRed: 0.73, green: 0.27, blue: 0.61, alpha: 0.71))
        context.fill(CGRect(x: 0, y: 0, width: 19, height: 13))
        let image = try XCTUnwrap(context.makeImage())
        let metadata = DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 19, height: 13))
        let reply = try XCTUnwrap(DocumentReceivedPDFWire.encode(metadata: metadata, image: image))
        let result = try XCTUnwrap(DocumentNaturalWire.decode(reply))
        XCTAssertEqual(result.image.colorSpace, image.colorSpace)
        XCTAssertEqual(result.image.bitmapInfo, image.bitmapInfo)
        XCTAssertEqual(result.image.bitsPerComponent, 16)
        XCTAssertEqual(result.image.bitsPerPixel, 64)
        let expected = try XCTUnwrap(image.dataProvider?.data) as Data
        let actual = try XCTUnwrap(result.image.dataProvider?.data) as Data
        for y in 0 ..< 13 {
            XCTAssertEqual(actual.subdata(in: y * 152 ..< (y + 1) * 152), expected.subdata(in: y * 192 ..< y * 192 + 152))
        }
    }
    func testDisplayProfileEnvelopeResolvesOnlyTheMatchingTrustedSystemProfile() throws {
        let space = try XCTUnwrap(CGDisplayCopyColorSpace(CGMainDisplayID()))
        let profile = try XCTUnwrap(space.copyICCData()) as Data
        let context = try XCTUnwrap(CGContext(data: nil, width: 3, height: 2, bitsPerComponent: 16, bytesPerRow: 64, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue))
        context.setFillColor(CGColor(srgbRed: 0.73, green: 0.27, blue: 0.61, alpha: 0.71))
        context.fill(CGRect(x: 0, y: 0, width: 3, height: 2))
        let image = try XCTUnwrap(context.makeImage())
        let metadata = try XCTUnwrap(DocumentPDFWire.encode(DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 3, height: 2))))
        var reply = Data([68, 79, 67, 82, 65, 83, 84, 1])
        for value in [UInt32(metadata.count), UInt32(16), UInt32(64), image.bitmapInfo.rawValue, UInt32.max] {
            var value = value.littleEndian
            withUnsafeBytes(of: &value) { reply.append(contentsOf: $0) }
        }
        var fingerprint = Data(count: Int(CC_SHA256_DIGEST_LENGTH))
        fingerprint.withUnsafeMutableBytes { output in
            profile.withUnsafeBytes { _ = CC_SHA256($0.baseAddress, CC_LONG($0.count), output.bindMemory(to: UInt8.self).baseAddress) }
        }
        reply.append(fingerprint)
        reply.append(metadata)
        let raw = try XCTUnwrap(image.dataProvider?.data) as Data
        for y in 0 ..< 2 { reply.append(raw.subdata(in: y * 64 ..< y * 64 + 24)) }
        let result = try XCTUnwrap(DocumentNaturalWire.decode(reply))
        XCTAssertEqual(result.image.colorSpace, space)
        XCTAssertEqual(result.image.bitsPerComponent, 16)
        XCTAssertEqual(result.image.bitsPerPixel, 64)
        for offset in [28, 43, 59] {
            var invalid = reply
            invalid[offset] ^= 0xff
            XCTAssertNil(DocumentNaturalWire.decode(invalid))
        }
        XCTAssertNil(DocumentNaturalWire.decode(reply.dropLast()))
        XCTAssertNil(DocumentNaturalWire.decode(reply + Data([0])))
    }

}
