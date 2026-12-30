import LoomCore
import LoomUI
import XCTest
#if os(macOS)
import PlatformRasterMac
#endif
@testable import UniqueGiftBackground

final class UniqueGiftBackdropPixelTests: XCTestCase {
    private static let spaces: [LoomColorSpace] = {
        #if os(macOS)
        let names = [LoomColorSpace.sRGB, LoomColorSpace.displayP3, LoomColorSpace.adobeRGB1998]
        #else
        let names = [LoomColorSpace.sRGB]
        #endif
        return names.compactMap { LoomColorSpace(name: $0) }
    }()

    private func request(side: CGFloat, edge: UInt32 = 2, space: LoomColorSpace = spaces[0]) -> UniqueGiftBackgroundKey {
        UniqueGiftBackgroundKey(style: .item(giftCenterY: 20, cornerRadius: 0), size: CGSize(width: side, height: 40), colors: UniqueGiftColors(centerRGB: 1, edgeRGB: edge, patternRGB: 3), glyphId: nil, scale: 1, renderSpace: space)
    }

    func testBackdropKeepsItsColorsInEveryDisplaySpace() throws {
        let glyph = try XCTUnwrap(UniqueGiftGlyph(image: .square(1)))
        var reference: [UInt8]?
        for space in Self.spaces {
            let request = UniqueGiftBackgroundKey(style: .item(giftCenterY: 75, cornerRadius: 0), size: CGSize(width: 195, height: 150), colors: UniqueGiftColors(centerRGB: 0x3a80d0, edgeRGB: 0x204060, patternRGB: 0x102030), glyphId: 1, scale: 2, renderSpace: space)
            let image = try XCTUnwrap(request.render(glyph: glyph))
            XCTAssertEqual(image.width, 390)
            XCTAssertEqual(image.height, 300)
            #if os(macOS)
            XCTAssertEqual(image.colorSpace, space)
            #endif
            let bytes = try image.rgba()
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

    func testPlaceholderKeepsTheOrderOfTheChannels() throws {
        let image = try XCTUnwrap(request(side: 3, edge: 0xc08040).render(glyph: nil, placeholder: true))
        XCTAssertEqual(try image.rgba(), Array(repeating: [0xc0, 0x80, 0x40, 0xff], count: 3 * 40).flatMap { $0 })
    }

    func testTheInputGivesTheRecordedBytes() throws {
        let half = (0 ..< 96 * 96).flatMap { Array(repeating: UInt8($0 < 96 * 48 ? 255 : 0), count: 4) }
        let glyph = try XCTUnwrap(UniqueGiftGlyph(image: XCTUnwrap(LoomBitmap.image(half, width: 96, height: 96, bytesPerRow: 384, space: Self.spaces[0]))))
        let colors = UniqueGiftColors(centerRGB: 0xd18c96, edgeRGB: 0x8a4a5a, patternRGB: 0x3d1520)
        let profile = UniqueGiftBackgroundStyle.profile(avatarCenter: CGPoint(x: 87.3, y: 31.7), avatarSize: 50, defaultHeight: 140, gradientCenter: CGPoint(x: 0.42, y: 0.37))
        let pattern = UniqueGiftBackgroundStyle.item(giftCenterY: 57, cornerRadius: 16, patternOnly: true), side = CGSize(width: 114, height: 114)
        let recorded: [(UniqueGiftBackgroundStyle, CGSize, CGFloat, UInt64)] = [
            (.item(giftCenterY: 25.2, cornerRadius: 7.3), CGSize(width: 63.7, height: 51.3), 2, 10_996_474_621_168_781_694),
            (profile, CGSize(width: 180, height: 90), 1.5, 4_441_448_505_737_803_233),
            (pattern, side, 2, 11_426_062_325_539_679_420),
        ]
        for (style, size, scale, hash) in recorded {
            let key = UniqueGiftBackgroundKey(style: style, size: size, colors: colors, glyphId: 1, scale: scale, renderSpace: Self.spaces[0])
            let bytes = try XCTUnwrap(key.render(glyph: glyph)).stored()
            XCTAssertEqual(bytes.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }, hash, "\(style)")
        }
        let empty = UniqueGiftBackgroundKey(style: pattern, size: side, colors: colors, glyphId: nil, scale: 2, renderSpace: Self.spaces[0])
        XCTAssertEqual(try Set(XCTUnwrap(empty.render(glyph: nil)).stored()), [0])
    }

    func testASizeThatIsNotAPictureHasNoBackdrop() {
        for side in [0, -4, .nan, .infinity, 1e300] as [CGFloat] { XCTAssertNil(request(side: side).render(glyph: nil)) }
    }

    func testGlyphKeepsOnlyTheCoverageOfThePicture() throws {
        var drawing = LoomPictureDrawing(size: CGSize(width: 3, height: 2))
        drawing.fill(CGRect(x: 1, y: 0, width: 1, height: 2), LoomColor(red: 1, green: 0, blue: 0, alpha: 1))
        let glyph = try XCTUnwrap(UniqueGiftGlyph(image: XCTUnwrap(drawing.image())))
        let row = [[0, 0, 0, 0], [0xff, 0xff, 0xff, 0xff], [0, 0, 0, 0]] as [[UInt8]]
        XCTAssertEqual(try glyph.template.rgba(), (row + row).flatMap { $0 })
    }

    func testBackdropOnScreenOutlivesTheUnusedTimeout() throws {
        var now: TimeInterval = 0
        let cache = UniqueGiftBackgroundCache(maximumCost: 1 << 20, idleTimeout: 300, unusedTimeout: 60, isHeld: isHeldElsewhere, expiresOnUse: false, keepsOversized: true, sweepInterval: 60, clock: { now })
        let keys = [request(side: 40), request(side: 41)]
        var renders = 0
        func image(_ key: UniqueGiftBackgroundKey) -> LoomPixelImage? {
            cache.background(for: key, byteCost: { $0.bytesPerRow * $0.height }) { renders += 1; return key.render(glyph: nil) }
        }
        let shown = try XCTUnwrap(image(keys[0]))
        try autoreleasepool { _ = try XCTUnwrap(image(keys[1])) }
        XCTAssertEqual(renders, 2)
        now = 61
        cache.removeExpired()
        withExtendedLifetime(shown) { XCTAssertTrue(image(keys[0]) === shown) }
        XCTAssertEqual(renders, 2)
        XCTAssertNotNil(image(keys[1]))
        XCTAssertEqual(renders, 3)
    }
}

extension LoomPixelImage {
    static func square(_ side: CGFloat) throws -> LoomPixelImage {
        var drawing = LoomPictureDrawing(size: CGSize(width: side, height: side))
        drawing.fill(drawing.bounds, .white)
        return try XCTUnwrap(drawing.image())
    }

    func stored() throws -> [UInt8] {
        #if os(macOS)
        return try [UInt8](XCTUnwrap(dataProvider?.data) as Data)
        #else
        return pixels
        #endif
    }

    func rgba() throws -> [UInt8] {
        #if os(macOS)
        let space = try XCTUnwrap(LoomColorSpace(name: LoomColorSpace.sRGB))
        return try [UInt8](XCTUnwrap(bytes(in: space, limit: .max)))
        #else
        return (0 ..< width * height).flatMap { index -> [UInt8] in
            let start = index / width * bytesPerRow + index % width * 4
            return [pixels[start + 2], pixels[start + 1], pixels[start], pixels[start + 3]]
        }
        #endif
    }
}

#if !canImport(ObjectiveC)
private func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result { try body() }
#endif
