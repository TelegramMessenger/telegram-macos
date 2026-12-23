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
        let dot = try XCTUnwrap(CGContext(data: nil, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        dot.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        dot.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        let glyph = try XCTUnwrap(UniqueGiftGlyph(image: XCTUnwrap(dot.makeImage())))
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
            let differences = zip(bytes, expected).map { abs(Int($0) - Int($1)) }
            XCTAssertLessThanOrEqual(differences.max() ?? 0, 5)
            XCTAssertLessThanOrEqual(Double(differences.reduce(0, +)) / Double(differences.count), 0.5)
        }
        let corner = try XCTUnwrap(reference).suffix(4)
        XCTAssertEqual(Array(corner), [0x20, 0x40, 0x60, 0xff])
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
