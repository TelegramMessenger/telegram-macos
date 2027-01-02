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
        var tinted: [UInt8] = [20, 40, 60, 128]
        ContentFilter(saturation: 0.8, tint: 0x40C0FF).applyBGRA(&tinted, width: 1, height: 1, bytesPerRow: 4)
        XCTAssertEqual(tinted, [25, 31, 14, 128])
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

    func testNativeBitmapsGoToThePlatformUnlessTheFilterIsIdentity() {
        let bitmap = NSObject()
        XCTAssertTrue(ContentFilter.none.apply(toNative: bitmap))
        XCTAssertFalse(ContentFilter.monochrome.apply(toNative: bitmap))
    }

    func testScalarApplyRGBMatchesMatrix() {
        let filters = [ContentFilter.monochrome, ContentFilter(saturation: 0.37, tint: 0x40C0FF), ContentFilter(saturation: 1.0, tint: 0xE0A060)]
        let samples: [UInt32] = [0x000000, 0xFFFFFF, 0xFF0000, 0x00FF00, 0x0000FF, 0x123456, 0xABCDEF, 0x807F01]
        for filter in filters {
            let m = filter.matrix
            for rgb in samples {
                let r = Double((rgb >> 16) & 0xff) / 255, g = Double((rgb >> 8) & 0xff) / 255, b = Double(rgb & 0xff) / 255
                let out = m.map { row in UInt32(min(255, max(0, ((row[0] * r + row[1] * g + row[2] * b) * 255).rounded()))) }
                let expected = (out[0] << 16) | (out[1] << 8) | out[2]
                XCTAssertEqual(filter.apply(rgb: rgb), expected)
            }
        }
    }

    func testAFrameNameCarriesItsFilter() {
        XCTAssertEqual(ContentFilter.none.marking("fs_1"), "fs_1")
        for filter in [ContentFilter.none, .monochrome, ContentFilter(saturation: 0.8, tint: 0xffdcaa)] {
            let marked = ContentFilter.marked(filter.marking("fs_1"))
            XCTAssertEqual(marked.frames, "fs_1")
            XCTAssertEqual(marked.filter, filter)
        }
    }
}
