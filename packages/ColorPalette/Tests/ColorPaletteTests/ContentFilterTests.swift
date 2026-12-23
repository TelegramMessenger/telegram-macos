import XCTest
import Colors
import PlatformServices
@testable import ColorPalette

final class ContentFilterTests: XCTestCase {
    private func components(_ color: PlatformColor) -> [Double] {
        return [Double(color.redComponent), Double(color.greenComponent), Double(color.blueComponent), Double(color.alphaComponent)]
    }

    func testIdentityLeavesColorsAndPixelsAlone() {
        let color = PlatformColor(red: 0.2, green: 0.4, blue: 0.9, alpha: 0.5)
        XCTAssertTrue(ContentFilter.none.isIdentity)
        XCTAssertTrue(ContentFilter.none.apply(color) == color)
        var pixels: [UInt8] = [10, 20, 30, 255]
        ContentFilter.none.applyBGRA(&pixels, width: 1, height: 1, bytesPerRow: 4)
        XCTAssertEqual(pixels, [10, 20, 30, 255])
    }

    func testMonochromeTurnsColorsIntoTheirLuma() {
        let red = components(ContentFilter.monochrome.apply(PlatformColor(red: 1, green: 0, blue: 0, alpha: 0.7)))
        XCTAssertEqual(red[0], 0.299, accuracy: 0.002)
        XCTAssertEqual(red[1], 0.299, accuracy: 0.002)
        XCTAssertEqual(red[2], 0.299, accuracy: 0.002)
        XCTAssertEqual(red[3], 0.7, accuracy: 0.002)
    }

    func testMonochromeOnBGRAPixelsKeepsPremultipliedAlpha() {
        var pixels: [UInt8] = [0, 0, 255, 255, 0, 255, 0, 255, 255, 0, 0, 255, 20, 40, 60, 128]
        let checked: (inout [UInt8], Int, Int, Int) -> Void = ContentFilter.monochrome.applyBGRA
        checked(&pixels, 4, 1, 16)
        XCTAssertEqual(pixels, [76, 76, 76, 255, 150, 150, 150, 255, 29, 29, 29, 255, 44, 44, 44, 128])
        var padded: [UInt8] = [0, 0, 255, 255, 9, 9, 9, 9, 255, 0, 0, 255, 7, 7, 7, 7]
        checked(&padded, 1, 2, 8)
        XCTAssertEqual(padded, [76, 76, 76, 255, 9, 9, 9, 9, 29, 29, 29, 255, 7, 7, 7, 7])
    }

    func testCheckedBGRAPixelsRefuseLayoutsOutsideTheArray() {
        let original: [UInt8] = [0, 0, 255, 255, 0, 255, 0, 255, 255, 0, 0, 255]
        let layouts: [(width: Int, height: Int, bytesPerRow: Int)] = [
            (4, 1, 16), (1, 3, 8), (2, 1, 4), (0, 1, 4), (1, 0, 4), (-1, 1, 4), (1, 1, -4),
            (Int.max, 1, Int.max), (1, Int.max, 4), (1, 2, Int.max)
        ]
        for layout in layouts {
            var pixels = original
            ContentFilter.monochrome.applyBGRA(&pixels, width: layout.width, height: layout.height, bytesPerRow: layout.bytesPerRow)
            XCTAssertEqual(pixels, original, "\(layout)")
        }
        var exact = original
        ContentFilter.monochrome.applyBGRA(&exact, width: 1, height: 2, bytesPerRow: 8)
        XCTAssertNotEqual(exact, original)
    }

    func testPartialSaturationAndTintBuildTheExpectedMatrix() {
        let half = ContentFilter(saturation: 0.5)
        let red = components(half.apply(PlatformColor(red: 1, green: 0, blue: 0, alpha: 1)))
        XCTAssertEqual(red[0], 0.5 + 0.5 * 0.299, accuracy: 0.002)
        XCTAssertEqual(red[1], 0.5 * 0.299, accuracy: 0.002)
        let sepia = ContentFilter(saturation: 0, tint: 0xFF8000)
        XCTAssertFalse(sepia.isIdentity)
        let white = components(sepia.apply(PlatformColor(red: 1, green: 1, blue: 1, alpha: 1)))
        XCTAssertEqual(white[0], 1, accuracy: 0.002)
        XCTAssertEqual(white[1], 128.0 / 255.0, accuracy: 0.002)
        XCTAssertEqual(white[2], 0, accuracy: 0.002)
        XCTAssertEqual(ContentFilter(saturation: 4).saturation, 1)
        XCTAssertEqual(ContentFilter(saturation: -1).saturation, 0)
    }

    func testFilterAndFontFamilyEncodeStably() throws {
        let filters: [ContentFilter] = [.none, .monochrome, ContentFilter(saturation: 0.3, tint: 0x123456)]
        for filter in filters {
            let data = try JSONEncoder().encode(filter)
            XCTAssertEqual(try JSONDecoder().decode(ContentFilter.self, from: data), filter)
        }
        XCTAssertEqual(ThemeFontFamily.allCases.map(\.rawValue), ["system", "rounded", "serif", "monospaced", "helveticaNeue", "avenirNext", "openSans"])
        XCTAssertEqual(ThemeFontFamily(rawValue: "serif"), .serif)
    }

    func testPlatformImageMatchesBGRAForEveryKindOfFilter() throws {
        let width = 37, height = 23
        var rgba = [UInt8](), bgra = [UInt8]()
        for index in 0 ..< width * height {
            let alpha = UInt8(index % 256)
            let red = UInt8(index * 17 % (Int(alpha) + 1))
            let green = UInt8(index * 47 % (Int(alpha) + 1))
            let blue = UInt8(index * 71 % (Int(alpha) + 1))
            rgba += [red, green, blue, alpha]
            bgra += [blue, green, red, alpha]
        }
        let source = PlatformPixels(premultipliedRGBA: Data(rgba), colorSpace: .displayP3)
        let image = try XCTUnwrap(PlatformImage(width: width, height: height, scale: 2, pixels: source))
        XCTAssertEqual(ContentFilter.none.apply(to: image), image)
        let filters = [ContentFilter.monochrome, ContentFilter(saturation: 0.5), ContentFilter(saturation: 0, tint: 0x704214), ContentFilter(saturation: 1, tint: 0xFF8000), ContentFilter(saturation: 0.3, tint: 0x123456)]
        for filter in filters {
            let filtered = filter.apply(to: image)
            XCTAssertEqual(filtered.size, image.size)
            XCTAssertEqual(filtered.scale, image.scale)
            let output = try XCTUnwrap(filtered.pixels)
            XCTAssertEqual(output.colorSpace, .displayP3)
            var expected = bgra
            filter.applyBGRA(&expected, width: width, height: height, bytesPerRow: width * 4)
            #if canImport(Accelerate)
            var native = bgra
            filter.applyBGRA(bytes: &native, width: width, height: height, bytesPerRow: width * 4)
            XCTAssertEqual(expected, native)
            #endif
            for index in stride(from: 0, to: expected.count, by: 4) {
                expected.swapAt(index, index + 2)
                XCTAssertEqual(expected[index + 3], rgba[index + 3])
            }
            XCTAssertEqual(output.premultipliedRGBA, Data(expected))
            XCTAssertNotEqual(output, source)
        }
        XCTAssertEqual(image.pixels, source)
    }

    func testZeroSaturationStillAppliesTintToEachChannel() {
        var pixels: [UInt8] = [0, 0, 255, 255, 0, 255, 0, 255, 128, 0, 0, 128]
        ContentFilter(saturation: 0, tint: 0xff0000).applyBGRA(&pixels, width: 3, height: 1, bytesPerRow: 12)
        XCTAssertEqual(pixels, [0, 0, 76, 255, 0, 0, 150, 255, 0, 0, 15, 128])
    }

    func testMalformedImageStorageIsNotFiltered() {
        let invalid = PlatformImage(width: 1, height: 1, scale: .infinity, storage: PlatformImage.empty.storage)
        XCTAssertEqual(ContentFilter.monochrome.apply(to: invalid), invalid)
        for width in [2, Int.max, Int.max / 4] {
            let image = PlatformImage(width: width, height: 2, storage: PlatformImage.empty.storage)
            XCTAssertEqual(ContentFilter.monochrome.apply(to: image), image)
        }
    }
}
