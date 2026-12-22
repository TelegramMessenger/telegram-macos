import XCTest
import AppKit
import CommonCrypto
import IOSurface
import BoundedMemory
@testable import DocumentXPC
import DocumentNative

final class DocumentDeferredPixelIdentityTests: XCTestCase {
    private func context(width: Int = 71, height: Int = 41) throws -> CGContext {
        let row = IOSurfaceAlignProperty(kIOSurfaceBytesPerRow, width * 4)
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
        XCTAssertTrue(document_bitmap_fill(context, 0))
        context.setFillColor(CGColor(red: 0.8, green: 0.2, blue: 0.1, alpha: 0.5))
        context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
        return context
    }

    private func digest(prefix: String, context: CGContext) throws -> Data {
        var hash = CC_SHA256_CTX()
        CC_SHA256_Init(&hash)
        let header = Array(prefix.utf8CString)
        CC_SHA256_Update(&hash, header, CC_LONG(header.count))
        let pixels = [UInt8](try XCTUnwrap(context.makeImage()?.dataProvider?.data) as Data)
        XCTAssertEqual(pixels.count, context.bytesPerRow * context.height)
        CC_SHA256_Update(&hash, pixels, CC_LONG(pixels.count))
        var result = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256_Final(&result, &hash)
        return Data(result)
    }

    func testDeferredDigestDeterminismNamespacesAndMutationIsolation() throws {
        let image = try XCTUnwrap(context().makeImage())
        let transport = try context()
        XCTAssertTrue(document_bitmap_fill(transport, 0))
        transport.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let expected = try digest(prefix: "vision:71:41", context: transport)
        XCTAssertTrue(document_bitmap_fill(transport, 0x5a))
        XCTAssertEqual(DocumentClient.pixelDigest(image: image, prefix: "vision:71:41"), expected)
        XCTAssertNotEqual(try digest(prefix: "vision:71:41", context: transport), expected)
        for _ in 0 ..< 8 {
            XCTAssertTrue(document_bitmap_fill(try context(width: 83), 0xff))
            XCTAssertEqual(DocumentClient.pixelDigest(image: image, prefix: "vision:71:41"), expected)
        }
        let other = try XCTUnwrap(context(width: 72).makeImage())
        XCTAssertNotEqual(expected, DocumentClient.pixelDigest(image: other, prefix: "vision:72:41"))
        XCTAssertNotEqual(expected, DocumentClient.pixelDigest(image: image, prefix: "native-pixels:71:41"))
    }

    func testCopyStagingStreamsTilesAndMatchesSixKDigestWithReusableScratch() throws {
        for space in [CGColorSpaceCreateDeviceRGB(), try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))] {
            for alpha in [CGImageAlphaInfo.premultipliedLast, .premultipliedFirst, .noneSkipLast] {
                let source = try XCTUnwrap(CGContext(data: nil, width: 71, height: 41, bitsPerComponent: 8, bytesPerRow: 320, space: space, bitmapInfo: alpha.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
                for x in 0 ..< 71 {
                    source.setFillColor(CGColor(red: CGFloat(x) / 71, green: 0.37, blue: 0.91, alpha: CGFloat(x) / 71))
                    source.fill(CGRect(x: x, y: 0, width: 1, height: 31))
                }
                let image = try XCTUnwrap(source.makeImage())
                let original = try context(), staged = try context()
                XCTAssertTrue(document_bitmap_fill(original, 0)); XCTAssertTrue(document_bitmap_fill(staged, 0))
                original.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                DocumentClient.drawPixels(image: image, context: staged)
                XCTAssertEqual(try digest(prefix: "pixels", context: staged), try digest(prefix: "pixels", context: original))
            }
        }
        let tallSrc = try context(height: 197)
        for y in 0 ..< tallSrc.height {
            tallSrc.setFillColor(CGColor(red: CGFloat(y % 251) / 251, green: 0.37, blue: 0.91, alpha: CGFloat(y % 127) / 127))
            tallSrc.fill(CGRect(x: 0, y: y, width: tallSrc.width, height: 1))
        }
        let tall = try XCTUnwrap(tallSrc.makeImage())
        let canonical = try context(height: 197)
        XCTAssertTrue(document_bitmap_fill(canonical, 0))
        canonical.draw(tall, in: CGRect(x: 0, y: 0, width: tall.width, height: tall.height))
        var chunks: [Int] = []
        let expectedTall = try digest(prefix: "vision:71:197", context: canonical)
        XCTAssertEqual(DocumentClient.pixelDigest(image: tall, prefix: "vision:71:197", didHashBytes: { chunks.append($0) }), expectedTall)
        XCTAssertEqual(chunks.count, 4)
        XCTAssertEqual(chunks.reduce(0, +), canonical.bytesPerRow * canonical.height)
        XCTAssertLessThanOrEqual(chunks.max() ?? Int.max, canonical.bytesPerRow * 64)

        let scratch = try XCTUnwrap(DocumentClient.makePixelDigestContext(image: tall))
        let storage = try XCTUnwrap(scratch.data)
        XCTAssertTrue(document_bitmap_fill(scratch, 0x5a))
        XCTAssertEqual(DocumentClient.pixelDigest(image: tall, prefix: "vision:71:197", context: scratch), expectedTall)
        XCTAssertEqual(scratch.data, storage)
        XCTAssertEqual(scratch.height, 64)

        let sixK = try XCTUnwrap(context(width: 6000, height: 3375).makeImage())
        let sixKCanonical = try context(width: 6000, height: 3375)
        XCTAssertTrue(document_bitmap_fill(sixKCanonical, 0))
        sixKCanonical.draw(sixK, in: CGRect(x: 0, y: 0, width: sixK.width, height: sixK.height))
        var maximumChunk = 0
        XCTAssertEqual(DocumentClient.pixelDigest(image: sixK, prefix: "vision:6000:3375", didHashBytes: { maximumChunk = max(maximumChunk, $0) }), try digest(prefix: "vision:6000:3375", context: sixKCanonical))
        XCTAssertLessThanOrEqual(maximumChunk, sixKCanonical.bytesPerRow * 64)
    }

    func testPixelInitializationChannelOrderStagingAndNativeBitmapDigestBounds() throws {
        for bgra in [false, true] {
            let info = bgra ? CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue : CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
            let c = try XCTUnwrap(CGContext(data: nil, width: 71, height: 15, bitsPerComponent: 8, bytesPerRow: 320, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: info))
            XCTAssertEqual(DocumentClient.usesBGRATransport(try XCTUnwrap(c.makeImage())), bgra)
        }
        for width in [1, 127, 300] {
            let height = 15
            let image = try makeTestImage(width: width, height: height) { c in
                c.setFillColor(CGColor(red: 0.3, green: 0.6, blue: 0.1, alpha: 0.25))
                c.fill(CGRect(x: 0, y: 0, width: width / 2, height: height))
            }
            guard let surface = DocumentLimits.makeSurface(width: width, height: height, clear: false) else { throw XCTSkip("IOSurface is unavailable") }
            let row = surface.bytesPerRow, allocation = surface.allocationSize
            XCTAssertTrue(SurfaceBytes.write(Data(repeating: 0xa5, count: allocation), to: surface, at: 0))
            let rendered = try XCTUnwrap(HeapBytes.render(width: width, height: height, bytesPerRow: row, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue, limit: allocation) { $0.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height)); return true })
            DocumentClient.initializePixels(image: image, context: try XCTUnwrap(DocumentLimits.context(surface)), surface: surface)
            XCTAssertEqual(SurfaceBytes.copy(surface, offset: 0, count: allocation), rendered + Data(count: allocation - rendered.count))
        }
        let bitmap = try XCTUnwrap(CGContext(data: nil, width: 4, height: 3, bitsPerComponent: 8, bytesPerRow: 32, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        XCTAssertTrue(document_bitmap_ready(bitmap))
        bitmap.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        bitmap.fill(CGRect(x: 0, y: 0, width: 8, height: 3))
        for width in [16, 32, 64] { XCTAssertTrue(document_bitmap_clear_padding(bitmap, width)) }
        let padded = try XCTUnwrap(bitmap.makeImage()?.dataProvider?.data) as Data
        for y in 0 ..< 3 {
            XCTAssertEqual(padded[y * 32 ..< y * 32 + 16], Data(repeating: 0xff, count: 16))
            XCTAssertEqual(padded[y * 32 + 16 ..< y * 32 + 32], Data(count: 16))
        }
        let source = Data((0 ..< 56).map { UInt8($0) }) as CFData
        for (src, sr, active, rows) in [(source, 16, 16, 4), (source, 16, 33, 1), (source, 8, 16, 1), (source, 16, 16, 0), (source, 16, 0, 2), (Data(count: 55) as CFData, 20, 16, 3), (source, 12, 16, 3), (Data() as CFData, 16, 16, 1), (source, Int.max, 16, 3)] {
            XCTAssertFalse(document_bitmap_copy_rows(bitmap, src, sr, active, rows))
        }
        XCTAssertTrue(document_bitmap_copy_rows(bitmap, source, 20, 16, 3))
        let copied = try XCTUnwrap(bitmap.makeImage()?.dataProvider?.data) as Data
        for y in 0 ..< 3 { XCTAssertEqual(copied[y * 32 ..< y * 32 + 16], Data((y * 20 ..< y * 20 + 16).map { UInt8($0) })) }
        XCTAssertTrue(document_bitmap_fill(bitmap, 0))
        XCTAssertEqual(try XCTUnwrap(bitmap.makeImage()?.dataProvider?.data) as Data, Data(count: 96))

        let small = try XCTUnwrap(CGContext(data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 16, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        XCTAssertTrue(document_bitmap_fill(small, 0x5a))
        var bitmapBytes = [UInt8](repeating: 0, count: 32)
        XCTAssertTrue(document_bitmap_read(small, 0, &bitmapBytes, 32))
        XCTAssertEqual(Data(bitmapBytes), Data(repeating: 0x5a, count: 32))
        XCTAssertFalse(document_bitmap_read(small, 1, &bitmapBytes, 32))
        XCTAssertFalse(document_bitmap_read(small, 33, &bitmapBytes, 0))
        XCTAssertTrue(document_bitmap_fill(small, 0))
        var sha = CC_SHA256_CTX()
        CC_SHA256_Init(&sha)
        XCTAssertFalse(document_digest_bitmap(&sha, small, 33))
        XCTAssertFalse(document_digest_bitmap(&sha, small, Int.max))
        XCTAssertTrue(document_digest_bitmap(&sha, small, 0))
        XCTAssertTrue(document_digest_bitmap(&sha, small, 32))
        XCTAssertTrue(document_digest_data(&sha, Data() as CFData))
        XCTAssertTrue(document_digest_data(&sha, Data([1, 2, 3]) as CFData))
        var out = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
        CC_SHA256_Final(&out, &sha)
        XCTAssertEqual(Data(out), HeapBytes.sha256(Data(count: 32) + Data([1, 2, 3])))
    }
}
