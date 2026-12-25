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

    func testEveryPixelFollowsTheRoundedMatrix() {
        let levels: [UInt8] = [0, 1, 2, 17, 64, 127, 128, 200, 254, 255]
        var original: [UInt8] = []
        for blue in levels { for green in levels { for red in levels {
            original += [blue, green, red, blue ^ red]
            if green == 17 { original += [blue, green, red, 9, 0, 0, 0, red, blue, green, red, 255] }
        } } }
        let filters = [ContentFilter.monochrome, ContentFilter(saturation: 0.37), ContentFilter(tint: 0xFFFFFF), ContentFilter(saturation: 0.8, tint: 0x40C0FF)]
        for filter in filters {
            let weights = filter.matrix.map { row in row.map { Int(($0 * 1024).rounded()) } }
            var pixels = original
            filter.applyBGRA(&pixels, width: original.count / 8, height: 2, bytesPerRow: original.count / 2)
            for start in stride(from: 0, to: original.count, by: 4) {
                let source = (0 ..< 3).map { Int(original[start + 2 - $0]) }
                let expected = weights.map { row in UInt8(clamping: (row[0] * source[0] + row[1] * source[1] + row[2] * source[2] + 512) / 1024) }
                XCTAssertEqual(Array(pixels[start ..< start + 4]), [expected[2], expected[1], expected[0], original[start + 3]])
            }
        }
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

    func testSearchThemeCarriesTheIconColorInsteadOfRenderedImages() {
        let palette = darkPalette
        let theme = SearchTheme(palette.grayBackground, palette.grayIcon, { "Search" }, palette.text, palette.grayText)
        XCTAssertEqual(theme.iconColor?.argb, 0xFF8699A3)
        XCTAssertEqual(theme.placeholder(), "Search")
        XCTAssertNil(SearchTheme(.grayBackground, nil, theme.placeholder, .text, .grayText).iconColor)
    }

    func testAlignedPaddedAndUnalignedWidthsMatchRoundedMatrixAndPreservePadding() {
        let filters = [
            ContentFilter.monochrome,
            ContentFilter(saturation: 1.0, tint: 0xE0A060),
            ContentFilter(saturation: 0.37, tint: 0x40C0FF),
            ContentFilter(saturation: 0.0, tint: 0xFF8000),
            ContentFilter(saturation: 0.55)
        ]
        for filter in filters {
            let weights = filter.matrix.map { row in row.map { Int(($0 * 1024).rounded()) } }
            for width in [1, 2, 3, 4, 5, 7, 8, 9, 15, 16, 17] {
                for pad in [0, 1, 4, 7] {
                    let height = 3, bpr = width * 4 + pad
                    var original = [UInt8](repeating: 0xA5, count: bpr * height)
                    for row in 0 ..< height {
                        for col in 0 ..< width {
                            let i = row * bpr + col * 4
                            let zero = (row == 1 && col < 4)
                            original[i] = zero ? 0 : UInt8(truncatingIfNeeded: (row * 53 + col * 29 + 17))
                            original[i + 1] = zero ? 0 : UInt8(truncatingIfNeeded: (row * 71 + col * 43 + 9))
                            original[i + 2] = zero ? 0 : UInt8(truncatingIfNeeded: (row * 97 + col * 61 + 3))
                            original[i + 3] = UInt8(truncatingIfNeeded: row * 37 + col * 13 + 1)
                        }
                    }
                    var pixels = original
                    filter.applyBGRA(&pixels, width: width, height: height, bytesPerRow: bpr)
                    for row in 0 ..< height {
                        for col in 0 ..< width {
                            let i = row * bpr + col * 4
                            let src = [Int(original[i + 2]), Int(original[i + 1]), Int(original[i])]
                            let exp = weights.map { r in UInt8(clamping: (r[0] * src[0] + r[1] * src[1] + r[2] * src[2] + 512) / 1024) }
                            XCTAssertEqual([pixels[i], pixels[i + 1], pixels[i + 2], pixels[i + 3]], [exp[2], exp[1], exp[0], original[i + 3]], "w=\(width) pad=\(pad)")
                        }
                        for p in 0 ..< pad {
                            XCTAssertEqual(pixels[row * bpr + width * 4 + p], 0xA5, "padding w=\(width) pad=\(pad)")
                        }
                    }
                }
            }
        }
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

    func testTrailingBytesWithAlignedStrideMatchRoundedMatrixAndStayUntouched() {
        let filters = [
            ContentFilter.monochrome,
            ContentFilter(saturation: 1.0, tint: 0xE0A060),
            ContentFilter(saturation: 0.37, tint: 0x40C0FF)
        ]
        for filter in filters {
            let weights = filter.matrix.map { row in row.map { Int(($0 * 1024).rounded()) } }
            for extra in [1, 2, 3] {
                let width = 36, height = 5, bpr = 152
                let baseCount = (height - 1) * bpr + width * 4
                var original = [UInt8](repeating: 0x5C, count: baseCount + extra)
                for row in 0 ..< height {
                    for col in 0 ..< width {
                        let i = row * bpr + col * 4
                        original[i] = UInt8(truncatingIfNeeded: row * 41 + col * 19 + extra)
                        original[i + 1] = UInt8(truncatingIfNeeded: row * 67 + col * 23 + 5)
                        original[i + 2] = UInt8(truncatingIfNeeded: row * 89 + col * 31 + 11)
                        original[i + 3] = UInt8(truncatingIfNeeded: row * 17 + col * 13 + 7)
                    }
                }
                for tail in 0 ..< extra {
                    original[baseCount + tail] = UInt8(0xE1 + tail)
                }
                var pixels = original
                filter.applyBGRA(&pixels, width: width, height: height, bytesPerRow: bpr)
                for row in 0 ..< height {
                    for col in 0 ..< width {
                        let i = row * bpr + col * 4
                        let src = [Int(original[i + 2]), Int(original[i + 1]), Int(original[i])]
                        let exp = weights.map { r in UInt8(clamping: (r[0] * src[0] + r[1] * src[1] + r[2] * src[2] + 512) / 1024) }
                        XCTAssertEqual([pixels[i], pixels[i + 1], pixels[i + 2], pixels[i + 3]], [exp[2], exp[1], exp[0], original[i + 3]], "extra=\(extra)")
                    }
                }
                for tail in 0 ..< extra {
                    XCTAssertEqual(pixels[baseCount + tail], UInt8(0xE1 + tail), "trailing byte \(tail) extra=\(extra)")
                }
            }
        }
    }
}
