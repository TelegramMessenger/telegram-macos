import XCTest
import AppKit
@testable import DocumentXPC
@testable import DocumentServer

final class DocumentVisionNativeDescriptorTests: XCTestCase {
    private func context(width: Int = 71, height: Int = 41, bgra: Bool) throws -> CGContext {
        let row = (width * 4 + 63) & ~63
        let info = bgra ? CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue
        let result = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info))
        result.setFillColor(CGColor(srgbRed: 0.7, green: 0.2, blue: 0.9, alpha: 0.4))
        result.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        return result
    }

    private func wrapped(_ context: CGContext, bgra: Bool) throws -> CGImage {
        try XCTUnwrap(DocumentSurfaceImage.make(owner: context, bytes: XCTUnwrap(context.data), width: context.width, height: context.height, bytesPerRow: context.bytesPerRow, allocationSize: context.bytesPerRow * context.height, bgra: bgra))
    }

    private func canonical(_ image: CGImage) throws -> Data {
        let result = try XCTUnwrap(CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        result.setBlendMode(.copy)
        result.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return Data(bytes: try XCTUnwrap(result.data), count: result.bytesPerRow * result.height)
    }

    func testReceivedRGBARetainsTheOriginalVisionCGImageDescriptor() throws {
        let source = try context(bgra: false)
        let native = try XCTUnwrap(source.makeImage())
        let received = try wrapped(source, bgra: false)
        XCTAssertEqual(received.bitmapInfo, native.bitmapInfo)
        XCTAssertEqual(received.alphaInfo, native.alphaInfo)
        XCTAssertEqual(received.colorSpace, native.colorSpace)
        XCTAssertEqual(received.shouldInterpolate, native.shouldInterpolate)
        XCTAssertEqual(received.renderingIntent, native.renderingIntent)
    }

    func testReceivedBGRARetainsTheOriginalVisionCGImageDescriptor() throws {
        let source = try context(bgra: true)
        let native = try XCTUnwrap(source.makeImage())
        let received = try wrapped(source, bgra: true)
        XCTAssertEqual(received.bitmapInfo, native.bitmapInfo)
        XCTAssertEqual(received.alphaInfo, native.alphaInfo)
        XCTAssertEqual(received.colorSpace, native.colorSpace)
        XCTAssertEqual(received.shouldInterpolate, native.shouldInterpolate)
        XCTAssertEqual(received.renderingIntent, native.renderingIntent)
    }

    func testNativeDescriptorPreservesTranslucentPixelsAndRowPaddingInBothLayouts() throws {
        for bgra in [false, true] {
            let source = try context(bgra: bgra)
            let native = try XCTUnwrap(source.makeImage())
            let received = try wrapped(source, bgra: bgra)
            XCTAssertEqual(received.bytesPerRow, source.bytesPerRow)
            XCTAssertEqual(received.bitsPerComponent, native.bitsPerComponent)
            XCTAssertEqual(received.bitsPerPixel, native.bitsPerPixel)
            XCTAssertEqual(try canonical(received), try canonical(native))
        }
    }

    func testSixKReceivedDescriptorKeepsPixelsWithoutAnAdditionalRaster() throws {
        let source = try context(width: 6000, height: 3375, bgra: false)
        let native = try XCTUnwrap(source.makeImage())
        let received = try wrapped(source, bgra: false)
        XCTAssertEqual(received.bitmapInfo, native.bitmapInfo)
        XCTAssertEqual(received.width, native.width)
        XCTAssertEqual(received.height, native.height)
        source.data?.storeBytes(of: UInt8(123), as: UInt8.self)
        XCTAssertEqual((received.dataProvider?.data as Data?)?.first, 123)
    }
}
