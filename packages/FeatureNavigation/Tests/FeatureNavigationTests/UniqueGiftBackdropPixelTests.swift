import LoomApp; import LoomCore
import LoomUI
import PlatformServices
import XCTest
@testable import FeatureNavigation
#if DRAWS_PICTURES
import LoomDesktop
import LoomRenderer
#endif

func requireCollectibleRenderer() throws {
    #if DRAWS_PICTURES
    if !(LoomPictureBackends.current is LoomInkBackend) {
        LoomPictureBackends.current = nil
        DesktopStage.install()
    }
    #endif
}

final class UniqueGiftBackdropPixelTests: XCTestCase {
    func testBackdropKeepsItsColorsInEveryDisplaySpace() throws {
        try requireCollectibleRenderer()
        let glyph = try LoomPixelImage.white(1, 1)
        let colors = UniqueGiftColors(centerRGB: 0x3a80d0, edgeRGB: 0x204060, patternRGB: 0x102030)
        let pictures = try CollectiblePicture.displays.map { space -> [UInt8] in
            let picture = CollectiblePicture.sample(.item(giftCenterY: 75, cornerRadius: 0), size: CGSize(width: 195, height: 150), colors, scale: 2, space: space, patterned: true)
            let image = try XCTUnwrap(picture.render(glyph: glyph))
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
        try requireCollectibleRenderer()
        let image = try XCTUnwrap(CollectiblePicture.sample(size: CGSize(width: 3, height: 40), UniqueGiftColors(centerRGB: 1, edgeRGB: 0xc08040, patternRGB: 3)).plain(placeholder: true).render(glyph: nil))
        XCTAssertEqual(try image.rgba(), Array(repeating: [0xc0, 0x80, 0x40, 0xff], count: 3 * 40).flatMap { $0 })
    }

    func testTheInputGivesTheRecordedBytes() throws {
        try requireCollectibleRenderer()
        let glyph = try LoomPixelImage.white(96, 96, visible: 96 * 48)
        let profile = CollectibleStyle.profile(avatarCenter: CGPoint(x: 87.3, y: 31.7), avatarSize: 50, defaultHeight: 140, gradientCenter: CGPoint(x: 0.42, y: 0.37))
        let pattern = CollectibleStyle.item(giftCenterY: 57, cornerRadius: 16, patternOnly: true), side = CGSize(width: 114, height: 114)
        let recorded: [(CollectibleStyle, CGSize, CGFloat, UInt64, Int, Int, [UInt8])] = [
            (.item(giftCenterY: 25.2, cornerRadius: 7.3), CGSize(width: 63.7, height: 51.3), 2, 3_252_588_455_992_582_649, 10, 51, [138, 74, 90, 255]),
            (profile, CGSize(width: 180, height: 90), 1.5, 6_785_152_329_670_181_280, 250, 125, [138, 74, 90, 255]),
            (pattern, side, 2, 17_700_065_485_426_363_457, 5, 109, [21, 7, 11, 87]),
        ]
        func bytes(_ style: CollectibleStyle, _ size: CGSize, _ scale: CGFloat, _ glyph: LoomPixelImage?) throws -> [UInt8] {
            let colors = UniqueGiftColors(centerRGB: 0xd18c96, edgeRGB: 0x8a4a5a, patternRGB: 0x3d1520)
            let picture = CollectiblePicture.sample(style, size: size, colors, scale: scale, patterned: glyph != nil)
            return try XCTUnwrap(picture.render(glyph: glyph)).rgba()
        }
        for (style, size, scale, hash, x, y, rgba) in recorded {
            let result = try bytes(style, size, scale, glyph)
            let width = Int((size.width * scale).rounded(.up))
            XCTAssertEqual(result.count, width * Int((size.height * scale).rounded(.up)) * 4)
            XCTAssertEqual(Array(result.dropFirst((y * width + x) * 4).prefix(4)), rgba, "\(style)")
            XCTAssertEqual(result, try bytes(style, size, scale, glyph))
            XCTAssertNotEqual(result, try bytes(style, size, scale, nil))
            #if os(Linux)
            XCTAssertEqual(result.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }, hash, "\(style)")
            #endif
        }
        XCTAssertEqual(try Set(bytes(pattern, side, 2, nil)), [0])
    }

    func testASizeThatIsNotAPictureHasNoBackdrop() {
        for width in [0, -4, .nan, .infinity, 1e300] as [CGFloat] { XCTAssertNil(CollectiblePicture.sample(size: CGSize(width: width, height: 40)).render(glyph: nil)) }
    }

    func testGlyphKeepsOnlyTheCoverageOfThePicture() throws {
        var drawing = LoomPictureDrawing(size: CGSize(width: 3, height: 2))
        drawing.fill(CGRect(x: 1, y: 0, width: 1, height: 2), LoomColor(red: 1, green: 0, blue: 0, alpha: 1))
        let glyph = UniqueGiftPatternGlyphs.template(try XCTUnwrap(drawing.image()))
        let row = [[0, 0, 0, 0], [0xff, 0xff, 0xff, 0xff], [0, 0, 0, 0]] as [[UInt8]]
        XCTAssertEqual(try glyph.rgba(), (row + row).flatMap { $0 })
    }

    func testThePictureWithThePatternReplacesThePlainOneAndIsRenderedOnce() throws {
        let cache = CollectiblePictureCache(expiresOnUse: false), images = try (1 ... 3).map { try LoomPixelImage.white($0, 1) }
        let plain = CollectiblePicture.sample(space: CollectiblePicture.displays[1]), other = CollectiblePicture.sample()
        let full = CollectiblePicture.sample(space: CollectiblePicture.displays[1], patterned: true)
        XCTAssertEqual(full.plain(), plain)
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
        try requireCollectibleRenderer()
        var renders = 0
        let cache = CollectiblePictureCache(maximumCost: 1 << 20, idleTimeout: 300, unusedTimeout: 60, isHeld: isHeldElsewhere, expiresOnUse: false, keepsOversized: true, sweepInterval: 60, clock: { 0 })
        func image(_ width: CGFloat) -> LoomPixelImage? {
            let key = CollectiblePicture.sample(size: CGSize(width: width, height: 40))
            return cache.image(for: key) { renders += 1; return key.render(glyph: nil) }
        }
        let shown = try XCTUnwrap(image(40)), cost = cache.totalCost
        #if canImport(ObjectiveC)
        autoreleasepool { withExtendedLifetime(image(41)) { cache.removeExpired(now: 60) } }
        #else
        withExtendedLifetime(image(41)) { cache.removeExpired(now: 60) }
        #endif
        cache.removeExpired(now: 60)
        XCTAssertEqual(cache.totalCost, cost)
        withExtendedLifetime(shown) { XCTAssertTrue(image(40) === shown) }
        XCTAssertNotNil(image(41))
        XCTAssertEqual(renders, 3)
        cache.removeExpired(now: 300)
        withExtendedLifetime(shown) { XCTAssertEqual(cache.totalCost, 0) }
    }
}

extension CollectiblePicture {
    static let displays = [PlatformColorSpace.sRGB, .displayP3, .named("kCGColorSpaceAdobeRGB1998")].map { $0.cgColorSpace! }

    static func sample(_ style: CollectibleStyle = .item(giftCenterY: 20, cornerRadius: 0), size: CGSize = CGSize(width: 60, height: 40), _ colors: UniqueGiftColors = UniqueGiftColors(centerRGB: 1, edgeRGB: 2, patternRGB: 3), scale: CGFloat = 1, space: LoomColorSpace = displays[0], patterned: Bool = false) -> CollectiblePicture {
        let name = UniqueGiftLoomImages.name(CollectibleContent(colors: colors, pattern: patterned ? .fileId(7) : nil), style: style)
        return CollectiblePicture(name: name, size: size, scale: scale, space: space, glyphId: patterned ? 7 : nil)
    }
}

extension LoomPixelImage {
    static func white(_ width: Int, _ height: Int, visible: Int = .max) throws -> LoomPixelImage {
        let bytes = (0 ..< width * height * 4).map { UInt8($0 / 4 < visible ? 255 : 0) }
        return try XCTUnwrap(LoomBitmap.image(bytes, width: width, height: height, bytesPerRow: width * 4, space: CollectiblePicture.displays[0]))
    }

    func rgba() throws -> [UInt8] {
        try [UInt8](XCTUnwrap(PlatformImage(self).pixels(width: width, height: height, colorSpace: .sRGB)).premultipliedRGBA)
    }
}
