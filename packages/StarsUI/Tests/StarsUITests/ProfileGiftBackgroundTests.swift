import Colors; import AppKit
import XCTest
import PlatformServices
import UniqueGiftBackground
@testable import UniqueGiftRenderer
import TelegramTheme
@testable import StarsUI

final class ProfileGiftBackgroundTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        EnglishCatalog.install()
    }

    func testCollectibleRibbonUsesTheIOSOuterColorTransform() throws {
        let outer = PlatformColor(red: 58.0 / 255, green: 76.0 / 255, blue: 122.0 / 255, alpha: 1)
        let palette = GiftRibbonPalette.collectible(outer: outer)
        XCTAssertEqual(palette.count, 2)
        for (color, expected) in zip(palette, [[26.0, 58.0, 109.0], [46.0, 65.0, 127.0]]) {
            let rgb = try XCTUnwrap(color.sRGB)
            XCTAssertEqual(rgb.redComponent * 255, expected[0], accuracy: 1)
            XCTAssertEqual(rgb.greenComponent * 255, expected[1], accuracy: 1)
            XCTAssertEqual(rgb.blueComponent * 255, expected[2], accuracy: 1)
        }
    }

    func testBackdropKeepsItsColorsInEveryDisplaySpace() throws {
        let glyph = try XCTUnwrap(UniqueGiftGlyphMask(width: 1, height: 1, premultipliedRGBA: Data([255, 255, 255, 255])))
        var reference: [UInt8]?
        for name in [CGColorSpace.sRGB, CGColorSpace.displayP3, CGColorSpace.adobeRGB1998] {
            let space = try XCTUnwrap(CGColorSpace(name: name))
            let request = UniqueGiftBackgroundKey(geometry: .item(size: CGSize(width: 195, height: 150), giftCenterY: 75, cornerRadius: 0), colors: UniqueGiftColors(center: 0x3a80d0, edge: 0x204060, pattern: 0x102030), glyphId: 1, scale: 2, renderSpace: space)
            let image = try XCTUnwrap(request.render(glyph: glyph))
            XCTAssertEqual(image.width, 390)
            XCTAssertEqual(image.height, 300)
            XCTAssertEqual(image.colorSpace, space)
            let pixels = try XCTUnwrap(PlatformImage(image).pixels(width: 390, height: 300, colorSpace: .sRGB))
            let bytes = [UInt8](pixels.premultipliedRGBA)
            let expected = reference ?? bytes
            reference = expected
            XCTAssertEqual(bytes.count, expected.count)
            XCTAssertLessThanOrEqual(zip(bytes, expected).map { abs(Int($0) - Int($1)) }.max() ?? 0, 4)
        }
        let corner = try XCTUnwrap(reference).suffix(4)
        XCTAssertEqual(Array(corner), [0x20, 0x40, 0x60, 0xff])
    }

    func testGlyphMaskKeepsEveryAlphaValueInEveryBitmapFormat() throws {
        let first = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let last = CGImageAlphaInfo.premultipliedLast.rawValue
        let rgb = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB)), wide = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let formats: [(CGColorSpace, Int, UInt32, Bool)] = [
            (rgb, 8, first, true), (wide, 8, last, true), (CGColorSpaceCreateDeviceGray(), 8, last, true),
            (rgb, 16, last | CGBitmapInfo.byteOrder16Little.rawValue, true), (rgb, 8, CGImageAlphaInfo.noneSkipLast.rawValue, false),
        ]
        for (space, depth, info, hasAlpha) in formats {
            let context = try XCTUnwrap(CGContext(data: nil, width: 256, height: 2, bitsPerComponent: depth, bytesPerRow: 0, space: space, bitmapInfo: info))
            for column in 0 ..< 256 {
                context.setFillColor(CGColor(red: 0.6, green: 0.3, blue: 0.7, alpha: CGFloat(column) / 255))
                context.fill(CGRect(x: column, y: 1, width: 1, height: 1))
            }
            let mask = try XCTUnwrap(UniqueGiftGlyph(image: XCTUnwrap(context.makeImage()))).mask
            XCTAssertEqual([mask.width, mask.height], [256, 2])
            for column in 0 ..< 256 {
                XCTAssertLessThanOrEqual(abs(Int(mask.alpha[column]) - (hasAlpha ? column : 255)), 1, "\(depth) \(info) \(column)")
            }
            XCTAssertTrue(mask.alpha.suffix(256).allSatisfy { $0 == (hasAlpha ? 0 : 255) })
        }
        let provider = try XCTUnwrap(CGDataProvider(data: Data(0 ... 255) as CFData))
        let stencil = try XCTUnwrap(CGImage(maskWidth: 256, height: 1, bitsPerComponent: 8, bitsPerPixel: 8, bytesPerRow: 256, provider: provider, decode: nil, shouldInterpolate: false))
        XCTAssertEqual(try XCTUnwrap(UniqueGiftGlyph(image: stencil)).mask.alpha, (0 ... 255).reversed())
    }

    func testGlyphTemplateIsWhiteAndBuiltOnce() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 8, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 2, width: 4, height: 2))
        let glyph = try XCTUnwrap(UniqueGiftGlyph(image: XCTUnwrap(context.makeImage())))
        let lock = NSLock()
        var seen: [CGImage?] = []
        DispatchQueue.concurrentPerform(iterations: 16) { _ in
            let template = glyph.template
            lock.lock()
            seen.append(template)
            lock.unlock()
        }
        let template = try XCTUnwrap(glyph.template)
        XCTAssertTrue(seen.allSatisfy { $0 === template })
        let pixels = try XCTUnwrap(PlatformImage(template).pixels)
        XCTAssertEqual([UInt8](pixels.premultipliedRGBA), (0 ..< 32).flatMap { [UInt8](repeating: $0 < 16 && $0 % 8 < 4 ? 255 : 0, count: 4) })
    }

    func testBackdropOnScreenOutlivesTheUnusedTimeout() throws {
        var now: TimeInterval = 0
        let cache = UniqueGiftBackgroundCache(costLimit: 1 << 20, idleTimeout: 300, unusedIdleTimeout: 60, clock: { now })
        let keys = [CGFloat(40), 41].map { UniqueGiftBackgroundKey(geometry: .item(size: CGSize(width: $0, height: 40), giftCenterY: 20, cornerRadius: 0), colors: UniqueGiftColors(center: 1, edge: 2, pattern: 3), glyphId: nil, scale: 1, renderSpace: CGColorSpace(name: CGColorSpace.sRGB)!) }
        var renders = 0
        func image(_ key: UniqueGiftBackgroundKey) -> CGImage? {
            cache.background(for: key, byteCost: { $0.bytesPerRow * $0.height }) { renders += 1; return key.render(glyph: nil) }
        }
        let shown = try XCTUnwrap(image(keys[0]))
        try autoreleasepool { _ = try XCTUnwrap(image(keys[1])) }
        XCTAssertEqual(renders, 2)
        now = 61
        cache.sweepIdleEntries()
        withExtendedLifetime(shown) { XCTAssertTrue(image(keys[0]) === shown) }
        XCTAssertEqual(renders, 2)
        XCTAssertNotNil(image(keys[1]))
        XCTAssertEqual(renders, 3)
    }
}
