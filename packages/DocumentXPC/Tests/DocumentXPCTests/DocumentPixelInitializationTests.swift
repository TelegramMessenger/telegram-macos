import XCTest
import CoreGraphics
@testable import DocumentXPC

final class DocumentPixelInitializationTests: XCTestCase {
    func testTransportRetainsNativeChannelOrder() throws {
        for bgra in [false, true] {
            let info = bgra ? CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            let context = try XCTUnwrap(CGContext(data: nil, width: 71, height: 15, bitsPerComponent: 8, bytesPerRow: 320, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info))
            let image = try XCTUnwrap(context.makeImage())
            XCTAssertEqual(DocumentClient.usesBGRATransport(image), bgra)
        }
    }

    func testStagingOverwritesDirtyPixelsPaddingAndAllocationTail() throws {
        for width in [1, 127, 300] {
            let height = 15
            let row = (width * 4 + 63) / 64 * 64
            let allocation = row * height + 256
            let source = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            source.setFillColor(CGColor(red: 0.3, green: 0.6, blue: 0.1, alpha: 0.25))
            source.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
            let image = try XCTUnwrap(source.makeImage())
            var expected = Data(repeating: 0, count: allocation)
            var actual = Data(repeating: 0xa5, count: allocation)
            expected.withUnsafeMutableBytes { bytes in
                let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
                context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            }
            actual.withUnsafeMutableBytes { bytes in
                let context = CGContext(data: bytes.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)!
                DocumentClient.initializePixels(image: image, context: context, allocationSize: allocation)
            }
            XCTAssertEqual(actual, expected)
        }
    }
}
