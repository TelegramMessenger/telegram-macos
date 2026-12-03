import XCTest
import AppKit
import CommonCrypto
import IOSurface
@testable import DocumentXPC

final class DocumentDeferredPixelIdentityTests: XCTestCase {
    private func context(width: Int = 71, height: Int = 41) throws -> CGContext {
        let row = IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, width * 4)
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
        memset(try XCTUnwrap(context.data), 0, context.bytesPerRow * context.height)
        context.setFillColor(CGColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 0.5))
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        return context
    }

    private func digest(prefix: String, context: CGContext) throws -> Data {
        var hash = CC_SHA256_CTX()
        CC_SHA256_Init(&hash)
        prefix.utf8CString.withUnsafeBytes { _ = CC_SHA256_Update(&hash, $0.baseAddress, CC_LONG($0.count)) }
        CC_SHA256_Update(&hash, try XCTUnwrap(context.data), CC_LONG(context.bytesPerRow * context.height))
        var result = Data(count: Int(CC_SHA256_DIGEST_LENGTH))
        result.withUnsafeMutableBytes { _ = CC_SHA256_Final($0.bindMemory(to: UInt8.self).baseAddress, &hash) }
        return result
    }

    func testDeferredDigestUsesOriginalImageAfterTransportPixelsChange() throws {
        let source = try context()
        let image = try XCTUnwrap(source.makeImage())
        let transport = try context()
        memset(try XCTUnwrap(transport.data), 0, transport.bytesPerRow * transport.height)
        transport.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let expected = try digest(prefix: "vision:71:41", context: transport)
        memset(try XCTUnwrap(transport.data), 0x5a, transport.bytesPerRow * transport.height)
        XCTAssertEqual(DocumentClient.pixelDigest(image: image, prefix: "vision:71:41"), expected)
        XCTAssertNotEqual(try digest(prefix: "vision:71:41", context: transport), expected)
    }

    func testDeferredDigestKeepsPaddedRowsAndTransparentPixelsDeterministic() throws {
        let source = try context()
        let image = try XCTUnwrap(source.makeImage())
        let first = try XCTUnwrap(DocumentClient.pixelDigest(image: image, prefix: "vision:71:41"))
        for _ in 0 ..< 8 {
            let distraction = try context(width: 83)
            memset(try XCTUnwrap(distraction.data), 0xff, distraction.bytesPerRow * distraction.height)
            XCTAssertEqual(DocumentClient.pixelDigest(image: image, prefix: "vision:71:41"), first)
        }
    }

    func testDeferredDigestSeparatesDimensionsAndNativePixelNamespace() throws {
        let image = try XCTUnwrap(context().makeImage())
        let other = try XCTUnwrap(context(width: 72).makeImage())
        let value = try XCTUnwrap(DocumentClient.pixelDigest(image: image, prefix: "vision:71:41"))
        XCTAssertNotEqual(value, DocumentClient.pixelDigest(image: other, prefix: "vision:72:41"))
        XCTAssertNotEqual(value, DocumentClient.pixelDigest(image: image, prefix: "native-pixels:71:41"))
    }

    func testCopyStagingMatchesOriginalDrawAcrossColorSpacesAndAlpha() throws {
        let spaces = [CGColorSpaceCreateDeviceRGB(), try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))]
        for space in spaces {
            for alpha in [CGImageAlphaInfo.premultipliedLast, .premultipliedFirst, .noneSkipLast] {
                let source = try XCTUnwrap(CGContext(data: nil, width: 71, height: 41, bitsPerComponent: 8, bytesPerRow: 320, space: space, bitmapInfo: alpha.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
                for x in 0 ..< 71 {
                    source.setFillColor(CGColor(red: CGFloat(x) / 71, green: 0.37, blue: 0.91, alpha: CGFloat(x) / 71))
                    source.fill(CGRect(x: x, y: 0, width: 1, height: 31))
                }
                let image = try XCTUnwrap(source.makeImage())
                let original = try context()
                let staged = try context()
                for destination in [original, staged] {
                    memset(try XCTUnwrap(destination.data), 0, destination.bytesPerRow * destination.height)
                }
                original.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                DocumentClient.drawPixels(image: image, context: staged)
                XCTAssertEqual(try digest(prefix: "pixels", context: staged), try digest(prefix: "pixels", context: original))
            }
        }
    }

    func testDeferredIdentityStreamsNonMultipleHeightWithinBoundedTiles() throws {
        let source = try context(height: 197)
        for y in 0 ..< source.height {
            source.setFillColor(CGColor(red: CGFloat(y % 251) / 251, green: 0.37, blue: 0.91, alpha: CGFloat(y % 127) / 127))
            source.fill(CGRect(x: 0, y: y, width: source.width, height: 1))
        }
        let image = try XCTUnwrap(source.makeImage())
        let canonical = try context(height: 197)
        memset(try XCTUnwrap(canonical.data), 0, canonical.bytesPerRow * canonical.height)
        canonical.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        var chunks: [Int] = []
        let value = DocumentClient.pixelDigest(image: image, prefix: "vision:71:197", didHashBytes: { chunks.append($0) })
        XCTAssertEqual(value, try digest(prefix: "vision:71:197", context: canonical))
        XCTAssertEqual(chunks.count, 4)
        XCTAssertEqual(chunks.reduce(0, +), canonical.bytesPerRow * canonical.height)
        XCTAssertLessThanOrEqual(chunks.max() ?? Int.max, canonical.bytesPerRow * 64)
    }

    func testSixKDeferredIdentityMatchesUnchangedWholeImageDigest() throws {
        let source = try context(width: 6000, height: 3375)
        let image = try XCTUnwrap(source.makeImage())
        let canonical = try context(width: 6000, height: 3375)
        memset(try XCTUnwrap(canonical.data), 0, canonical.bytesPerRow * canonical.height)
        canonical.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        var maximumChunk = 0
        let value = DocumentClient.pixelDigest(image: image, prefix: "vision:6000:3375", didHashBytes: { maximumChunk = max(maximumChunk, $0) })
        XCTAssertEqual(value, try digest(prefix: "vision:6000:3375", context: canonical))
        XCTAssertLessThanOrEqual(maximumChunk, canonical.bytesPerRow * 64)
    }

    func testReservedScratchCanRecoverIdentityWithoutReplacingItsStorage() throws {
        let image = try XCTUnwrap(context(height: 197).makeImage())
        let scratch = try XCTUnwrap(DocumentClient.makePixelDigestContext(image: image))
        let storage = try XCTUnwrap(scratch.data)
        let expected = DocumentClient.pixelDigest(image: image, prefix: "vision:71:197")
        memset(storage, 0x5a, scratch.bytesPerRow * scratch.height)
        XCTAssertEqual(DocumentClient.pixelDigest(image: image, prefix: "vision:71:197", context: scratch), expected)
        XCTAssertEqual(scratch.data, storage)
        XCTAssertEqual(scratch.height, 64)
    }
}
