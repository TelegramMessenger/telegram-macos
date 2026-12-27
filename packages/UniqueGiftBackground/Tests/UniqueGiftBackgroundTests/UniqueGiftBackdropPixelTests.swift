import LoomCore
import LoomUI
import XCTest
#if os(macOS)
import PlatformRasterMac
#endif
@testable import UniqueGiftBackground
@testable import UniqueGiftRenderer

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
        UniqueGiftBackgroundKey(geometry: .item(size: CGSize(width: side, height: 40), giftCenterY: 20, cornerRadius: 0), colors: UniqueGiftColors(centerRGB: 1, edgeRGB: edge, patternRGB: 3), glyphId: nil, scale: 1, renderSpace: space)
    }

    func testBackdropKeepsItsColorsInEveryDisplaySpace() throws {
        let glyph = try XCTUnwrap(UniqueGiftGlyph(image: .square(1)))
        var reference: [UInt8]?
        for space in Self.spaces {
            let request = UniqueGiftBackgroundKey(geometry: .item(size: CGSize(width: 195, height: 150), giftCenterY: 75, cornerRadius: 0), colors: UniqueGiftColors(centerRGB: 0x3a80d0, edgeRGB: 0x204060, patternRGB: 0x102030), glyphId: 1, scale: 2, renderSpace: space)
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

    func testGlyphKeepsOnlyTheCoverageOfThePicture() throws {
        var drawing = LoomPictureDrawing(size: CGSize(width: 3, height: 2))
        drawing.fill(CGRect(x: 1, y: 0, width: 1, height: 2), LoomColor(red: 1, green: 0, blue: 0, alpha: 1))
        let glyph = try XCTUnwrap(UniqueGiftGlyph(image: XCTUnwrap(drawing.image())))
        let row = [[0, 0, 0, 0], [0xff, 0xff, 0xff, 0xff], [0, 0, 0, 0]] as [[UInt8]]
        XCTAssertEqual(try glyph.template.rgba(), (row + row).flatMap { $0 })
    }

    func testBackdropOnScreenOutlivesTheUnusedTimeout() throws {
        var now: TimeInterval = 0
        let cache = UniqueGiftBackgroundCache(costLimit: 1 << 20, idleTimeout: 300, unusedIdleTimeout: 60, isHeld: isHeldElsewhere, clock: { now })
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
