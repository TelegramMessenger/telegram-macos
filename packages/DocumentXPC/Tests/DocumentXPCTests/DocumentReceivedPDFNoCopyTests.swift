import XCTest
import AppKit
@testable import DocumentXPC

final class DocumentReceivedPDFNoCopyTests: XCTestCase {
    func testCompactNativeProviderIsRetainedWithoutCopyingPixels() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 400, height: 600, bitsPerComponent: 16, bytesPerRow: 3200, space: CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue))
        context.setFillColor(CGColor(srgbRed: 0.3, green: 0.6, blue: 0.9, alpha: 0.7))
        context.fill(CGRect(x: 0, y: 0, width: 400, height: 600))
        let image = try XCTUnwrap(context.makeImage())
        let provider = try XCTUnwrap(image.dataProvider?.data)
        let metadata = DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 400, height: 600))
        let parts = try XCTUnwrap(DocumentReceivedPDFWire.encodeParts(metadata: metadata, image: image))
        let pixels = parts.pixels as NSData
        XCTAssertEqual(pixels.bytes, UnsafeRawPointer(try XCTUnwrap(CFDataGetBytePtr(provider))))
        XCTAssertEqual(pixels.length, CFDataGetLength(provider))
        let original = try XCTUnwrap(CFDataGetBytePtr(provider)).pointee
        let mutable = try XCTUnwrap(pixels.mutableCopy() as? NSMutableData)
        mutable.mutableBytes.storeBytes(of: original ^ 0xff, as: UInt8.self)
        XCTAssertEqual(try XCTUnwrap(CFDataGetBytePtr(provider)).pointee, original)
        XCTAssertEqual(pixels.bytes.load(as: UInt8.self), original)
    }

    func testSplitReplyRetainsCompactEightAndSixteenBitPixelsWithExactDescriptors() throws {
        for half in [false, true] {
            let width = 24, height = 17
            let pixelBytes = half ? 8 : 4
            let bits = half ? 16 : 8
            let space = half ? CGColorSpace(name: CGColorSpace.extendedLinearSRGB)! : CGColorSpace(name: CGColorSpace.sRGB)!
            let info = half ? CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.floatComponents.rawValue | CGBitmapInfo.byteOrder16Little.rawValue : CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: bits, bytesPerRow: width * pixelBytes, space: space, bitmapInfo: info))
            context.setFillColor(CGColor(srgbRed: 0.19, green: 0.47, blue: 0.81, alpha: 0.63))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            let image = try XCTUnwrap(context.makeImage())
            let provider = try XCTUnwrap(image.dataProvider?.data)
            let metadata = DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 12, height: 8.5), renderedSize: CGSize(width: width, height: height), imageSize: CGSize(width: 12, height: 8.5))
            let parts = try XCTUnwrap(DocumentReceivedPDFWire.encodeParts(metadata: metadata, image: image))
            XCTAssertEqual(parts.pixels.bytes, UnsafeRawPointer(try XCTUnwrap(CFDataGetBytePtr(provider))))
            XCTAssertEqual(parts.pixels.length, CFDataGetLength(provider))
            let decoded = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: parts.metadata, pixels: parts.pixels))
            XCTAssertEqual(decoded.image.width, width)
            XCTAssertEqual(decoded.image.height, height)
            XCTAssertEqual(decoded.image.bitsPerComponent, image.bitsPerComponent)
            XCTAssertEqual(decoded.image.bitsPerPixel, image.bitsPerPixel)
            XCTAssertEqual(decoded.image.bytesPerRow, image.bytesPerRow)
            XCTAssertEqual(decoded.image.bitmapInfo, image.bitmapInfo)
            XCTAssertEqual(decoded.image.colorSpace, image.colorSpace)
            XCTAssertEqual(decoded.imageSize, metadata.imageSize)
            XCTAssertEqual(try XCTUnwrap(decoded.image.dataProvider?.data) as Data, provider as Data)
        }
    }

    func testDecodedPixelsKeepAnImmutableSnapshotOfMutableReplyStorage() throws {
        let bytes = Data(repeating: 0x44, count: 400 * 4)
        let provider = try XCTUnwrap(CGDataProvider(data: bytes as CFData))
        let image = try XCTUnwrap(CGImage(width: 20, height: 20, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: 80, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent))
        let metadata = DocumentPDFMetadata(text: "", pageCount: 1, pageSize: CGSize(width: 20, height: 20))
        let parts = try XCTUnwrap(DocumentReceivedPDFWire.encodeParts(metadata: metadata, image: image))
        let storage = try XCTUnwrap(parts.pixels.mutableCopy() as? NSMutableData)
        let decoded = try XCTUnwrap(DocumentReceivedPDFWire.decode(metadata: parts.metadata, pixels: storage))
        memset(storage.mutableBytes, 0, storage.length)
        XCTAssertEqual(try XCTUnwrap(decoded.image.dataProvider?.data) as Data, bytes)
    }
}
