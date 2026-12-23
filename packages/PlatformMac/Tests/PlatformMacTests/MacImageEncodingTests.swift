import AppKit
import XCTest
@testable import PlatformMac

final class MacImageEncodingTests: XCTestCase {
    func testTheInstalledCompressorIsAskedFirstAndImageIOEncodesTheRest() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage()), services = MacPlatform.makePlatformServices()
        let installed = MacPlatform.compressJPEG
        defer { MacPlatform.compressJPEG = installed }
        var asked: [Int32] = []
        MacPlatform.compressJPEG = { source, quality in
            XCTAssertTrue(source === image)
            asked.append(quality)
            return quality == 75 ? Data([1, 2]) : nil
        }
        XCTAssertEqual(services.jpegData(image, quality: 0.75), Data([1, 2]))
        let encoded = try XCTUnwrap(services.jpegData(image, quality: 0.2))
        XCTAssertEqual(Array(encoded.prefix(2)), [0xFF, 0xD8])
        let decoded = try XCTUnwrap(NSBitmapImageRep(data: encoded))
        XCTAssertEqual([decoded.pixelsWide, decoded.pixelsHigh], [8, 4])
        XCTAssertNil(services.jpegData(NSObject(), quality: 1))
        XCTAssertEqual(asked, [75, 20])
    }

    @MainActor
    func testFrozenBitmapRetainsItsStrideScaleAndNativeImageWhenInstalled() throws {
        _ = NSApplication.shared
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 6, bitsPerComponent: 8, bytesPerRow: 64,
                                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 0.1, green: 0.7, blue: 0.5, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 6))
        let image = NSImage(cgImage: try XCTUnwrap(context.makeImage()), size: CGSize(width: 4, height: 3))
        let snapshot = try XCTUnwrap(image.frozenBitmap)
        let native = try XCTUnwrap(snapshot.image.cgImage)
        XCTAssertEqual(snapshot.size, image.size)
        XCTAssertEqual(snapshot.byteCount, native.bytesPerRow * native.height)
        XCTAssertEqual(snapshot.image.scale, CGFloat(native.width) / image.size.width)
        XCTAssertNil(NSImage(size: .zero).frozenBitmap)
        let target = CALayer(), stale = CALayer()
        target.addSublayer(stale)
        snapshot.install(in: target)
        let tile = try XCTUnwrap(target.sublayers?.first)
        XCTAssertNil(stale.superlayer)
        XCTAssertEqual(target.sublayers?.count, 1)
        XCTAssertEqual(tile.frame, CGRect(origin: .zero, size: image.size))
        XCTAssertEqual(tile.contentsScale, snapshot.image.scale)
        XCTAssertEqual(tile.anchorPoint, .zero)
        XCTAssertEqual(tile.contentsGravity, .topLeft)
        XCTAssertTrue((tile.contents as AnyObject?) === native)
        snapshot.install(in: target)
        XCTAssertNil(tile.superlayer)
        XCTAssertEqual(target.sublayers?.count, 1)
    }
    func testWallpaperJPEGKeepsItsDisplayP3ProfileWithoutUsingTheFastCompressor() throws {
        let p3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                                               space: p3, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(red: 1, green: 0.1, blue: 0, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 4))
        let image = try XCTUnwrap(context.makeImage()), services = MacPlatform.makePlatformServices()
        let oldCompressor = MacPlatform.compressJPEG
        defer { MacPlatform.compressJPEG = oldCompressor }
        MacPlatform.compressJPEG = { _, _ in XCTFail("Wallpaper was sent through the profile-discarding compressor"); return nil }
        let bitmap = try XCTUnwrap(services.image(image))
        let data = try XCTUnwrap(services.jpegData(bitmap.storage.identity, quality: 0.7, preservingColorProfile: true))
        let decoded = try XCTUnwrap(NSBitmapImageRep(data: data)?.cgImage)
        XCTAssertEqual([decoded.width, decoded.height], [8, 4])
        XCTAssertNotNil(data.range(of: Data("ICC_PROFILE\0".utf8)))
        XCTAssertEqual(decoded.colorSpace?.name, p3.name)
    }

}
