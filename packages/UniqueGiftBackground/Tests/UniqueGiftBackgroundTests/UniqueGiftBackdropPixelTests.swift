import LoomApp; import LoomCore
import LoomUI
import PlatformServices
import XCTest
@testable import UniqueGiftBackground

final class UniqueGiftBackdropPixelTests: XCTestCase {
    func testBackdropKeepsItsColorsInEveryDisplaySpace() throws {
        let glyph = try XCTUnwrap(UniqueGiftGlyph(image: .white(1, 1)))
        let colors = UniqueGiftColors(centerRGB: 0x3a80d0, edgeRGB: 0x204060, patternRGB: 0x102030)
        let pictures = try UniqueGiftBackgroundKey.displays.map { space -> [UInt8] in
            let image = try XCTUnwrap(UniqueGiftBackgroundKey.sample(.item(giftCenterY: 75, cornerRadius: 0), size: CGSize(width: 195, height: 150), colors, scale: 2, space: space).render(glyph: glyph))
            XCTAssertEqual([image.width, image.height], [390, 300])
            #if os(macOS)
            XCTAssertEqual(image.colorSpace, space)
            #endif
            return try image.rgba()
        }
        for picture in pictures {
            XCTAssertEqual(picture.count, pictures[0].count)
            let differences = zip(picture, pictures[0]).map { abs(Int($0) - Int($1)) }
            XCTAssertLessThanOrEqual(differences.max() ?? 0, 5)
            XCTAssertLessThanOrEqual(Double(differences.reduce(0, +)) / Double(differences.count), 0.5)
        }
        XCTAssertEqual(pictures[0].suffix(4), [0x20, 0x40, 0x60, 0xff])
    }

    func testPlaceholderKeepsTheOrderOfTheChannels() throws {
        let image = try XCTUnwrap(UniqueGiftBackgroundKey.sample(size: CGSize(width: 3, height: 40), UniqueGiftColors(centerRGB: 1, edgeRGB: 0xc08040, patternRGB: 3)).render(glyph: nil, placeholder: true))
        XCTAssertEqual(try image.rgba(), Array(repeating: [0xc0, 0x80, 0x40, 0xff], count: 3 * 40).flatMap { $0 })
    }

    func testTheInputGivesTheRecordedBytes() throws {
        let glyph = try XCTUnwrap(UniqueGiftGlyph(image: .white(96, 96, visible: 96 * 48)))
        let profile = UniqueGiftBackgroundStyle.profile(avatarCenter: CGPoint(x: 87.3, y: 31.7), avatarSize: 50, defaultHeight: 140, gradientCenter: CGPoint(x: 0.42, y: 0.37))
        let pattern = UniqueGiftBackgroundStyle.item(giftCenterY: 57, cornerRadius: 16, patternOnly: true), side = CGSize(width: 114, height: 114)
        let recorded: [(UniqueGiftBackgroundStyle, CGSize, CGFloat, UInt64)] = [
            (.item(giftCenterY: 25.2, cornerRadius: 7.3), CGSize(width: 63.7, height: 51.3), 2, 10_996_474_621_168_781_694),
            (profile, CGSize(width: 180, height: 90), 1.5, 4_441_448_505_737_803_233),
            (pattern, side, 2, 11_426_062_325_539_679_420),
        ]
        func bytes(_ style: UniqueGiftBackgroundStyle, _ size: CGSize, _ scale: CGFloat, _ glyph: UniqueGiftGlyph?) throws -> [UInt8] {
            let colors = UniqueGiftColors(centerRGB: 0xd18c96, edgeRGB: 0x8a4a5a, patternRGB: 0x3d1520)
            return try XCTUnwrap(UniqueGiftBackgroundKey.sample(style, size: size, colors, scale: scale).render(glyph: glyph)).stored()
        }
        for (style, size, scale, hash) in recorded {
            XCTAssertEqual(try bytes(style, size, scale, glyph).reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }, hash, "\(style)")
        }
        XCTAssertEqual(try Set(bytes(pattern, side, 2, nil)), [0])
    }

    func testASizeThatIsNotAPictureHasNoBackdrop() {
        for width in [0, -4, .nan, .infinity, 1e300] as [CGFloat] { XCTAssertNil(UniqueGiftBackgroundKey.sample(size: CGSize(width: width, height: 40)).render(glyph: nil)) }
    }

    func testGlyphKeepsOnlyTheCoverageOfThePicture() throws {
        var drawing = LoomPictureDrawing(size: CGSize(width: 3, height: 2))
        drawing.fill(CGRect(x: 1, y: 0, width: 1, height: 2), LoomColor(red: 1, green: 0, blue: 0, alpha: 1))
        let glyph = try XCTUnwrap(UniqueGiftGlyph(image: XCTUnwrap(drawing.image())))
        let row = [[0, 0, 0, 0], [0xff, 0xff, 0xff, 0xff], [0, 0, 0, 0]] as [[UInt8]]
        XCTAssertEqual(try glyph.template.rgba(), (row + row).flatMap { $0 })
    }

    func testThePictureWithThePatternReplacesThePlainOneAndIsRenderedOnce() throws {
        let cache = UniqueGiftBackgroundCache(expiresOnUse: false), images = try (1 ... 3).map { try LoomPixelImage.white($0, 1) }
        let plain = UniqueGiftBackgroundKey.sample(space: UniqueGiftBackgroundKey.displays[1]), other = UniqueGiftBackgroundKey.sample()
        var full = plain
        full.glyphId = 7
        cache.insert(images[0], forKey: plain)
        cache.insert(images[1], forKey: other)
        XCTAssertNil(cache.image(for: full) { nil })
        XCTAssertTrue(cache.value(forKey: plain) === images[0])
        XCTAssertTrue(cache.image(for: full) { images[2] } === images[2])
        XCTAssertTrue(cache.image(for: full) { XCTFail(); return nil } === images[2])
        XCTAssertNil(cache.value(forKey: plain))
        XCTAssertTrue(cache.value(forKey: other) === images[1])
        XCTAssertEqual(cache.totalCost, 12)
    }

    func testBackdropOnScreenOutlivesTheUnusedTimeout() throws {
        var renders = 0
        let cache = UniqueGiftBackgroundCache(maximumCost: 1 << 20, idleTimeout: 300, unusedTimeout: 60, isHeld: isHeldElsewhere, expiresOnUse: false, keepsOversized: true, sweepInterval: 60, clock: { 0 })
        func image(_ width: CGFloat) -> LoomPixelImage? {
            let key = UniqueGiftBackgroundKey.sample(size: CGSize(width: width, height: 40))
            return cache.image(for: key) { renders += 1; return key.render(glyph: nil) }
        }
        let shown = try XCTUnwrap(image(40)), cost = cache.totalCost
        autoreleasepool { withExtendedLifetime(image(41)) { cache.removeExpired(now: 60) } }
        cache.removeExpired(now: 60)
        XCTAssertEqual(cache.totalCost, cost)
        withExtendedLifetime(shown) { XCTAssertTrue(image(40) === shown) }
        XCTAssertNotNil(image(41))
        XCTAssertEqual(renders, 3)
        cache.removeExpired(now: 300)
        withExtendedLifetime(shown) { XCTAssertEqual(cache.totalCost, 0) }
    }
}

extension UniqueGiftBackgroundKey {
    static let displays = [PlatformColorSpace.sRGB, .displayP3, .named("kCGColorSpaceAdobeRGB1998")].map { $0.cgColorSpace! }

    static func sample(_ style: UniqueGiftBackgroundStyle = .item(giftCenterY: 20, cornerRadius: 0), size: CGSize = CGSize(width: 60, height: 40), _ colors: UniqueGiftColors = UniqueGiftColors(centerRGB: 1, edgeRGB: 2, patternRGB: 3), scale: CGFloat = 1, space: LoomColorSpace = displays[0]) -> UniqueGiftBackgroundKey {
        UniqueGiftBackgroundKey(style: style, size: size, colors: colors, glyphId: nil, scale: scale, renderSpace: space)
    }
}

extension LoomPixelImage {
    static func white(_ width: Int, _ height: Int, visible: Int = .max) throws -> LoomPixelImage {
        let bytes = (0 ..< width * height * 4).map { UInt8($0 / 4 < visible ? 255 : 0) }
        return try XCTUnwrap(LoomBitmap.image(bytes, width: width, height: height, bytesPerRow: width * 4, space: UniqueGiftBackgroundKey.displays[0]))
    }

    func stored() throws -> [UInt8] {
        #if os(macOS)
        return try [UInt8](XCTUnwrap(dataProvider?.data) as Data)
        #else
        return pixels
        #endif
    }

    func rgba() throws -> [UInt8] {
        try [UInt8](XCTUnwrap(PlatformImage(self).pixels(width: width, height: height, colorSpace: .sRGB)).premultipliedRGBA)
    }
}
