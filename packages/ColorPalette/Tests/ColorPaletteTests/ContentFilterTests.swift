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

    #if canImport(CoreGraphics) && canImport(Accelerate)
    func testCheckedPixelsMatchTheImagePathForEveryKindOfFilter() {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!
        let info = CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        let context = CGContext(data: nil, width: 37, height: 23, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: info)!
        for index in 0 ..< 37 * 23 {
            let x = index % 37, y = index / 37
            context.setFillColor(red: CGFloat(x) / 36, green: CGFloat(y) / 22, blue: CGFloat((x * 7 + y * 13) % 32) / 31, alpha: CGFloat((x + y) % 5 + 1) / 5)
            context.fill(CGRect(x: x, y: y, width: 1, height: 1))
        }
        let image = context.makeImage()!
        let source = Array(image.dataProvider!.data! as Data)
        let filters = [ContentFilter.monochrome, ContentFilter(saturation: 0.5), ContentFilter(saturation: 0, tint: 0x704214), ContentFilter(saturation: 1, tint: 0xFF8000), ContentFilter(saturation: 0.3, tint: 0x123456)]
        for filter in filters {
            let filtered = filter.apply(to: image)
            let expected = Array(filtered.dataProvider!.data! as Data)
            var pixels = source
            filter.applyBGRA(&pixels, width: image.width, height: image.height, bytesPerRow: image.bytesPerRow)
            XCTAssertNotEqual(pixels, source)
            for row in 0 ..< image.height {
                XCTAssertEqual(pixels[row * image.bytesPerRow ..< row * image.bytesPerRow + image.width * 4], expected[row * filtered.bytesPerRow ..< row * filtered.bytesPerRow + image.width * 4], "\(filter) row \(row)")
            }
        }
    }

    func testBitmapLayoutsPickTheirChannelOrderAndUnknownOnesAreRefused() {
        var rgba: [UInt8] = [255, 0, 0, 255]
        let handled = ContentFilter.monochrome.apply(&rgba, width: 1, height: 1, bytesPerRow: 4, bitsPerPixel: 32, bitsPerComponent: 8, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue))
        XCTAssertTrue(handled)
        XCTAssertEqual(rgba, [76, 76, 76, 255])
        var wide: [UInt8] = Array(repeating: 200, count: 8)
        let refused = ContentFilter.monochrome.apply(&wide, width: 1, height: 1, bytesPerRow: 8, bitsPerPixel: 64, bitsPerComponent: 16, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue))
        XCTAssertFalse(refused)
        XCTAssertEqual(wide, Array(repeating: 200, count: 8))
    }

    func testImagesKeepTheirSizeAndColorSpace() {
        let space = CGColorSpace(name: CGColorSpace.displayP3)!
        let context = CGContext(data: nil, width: 3, height: 2, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        context.setFillColor(Platform.current.application.systemColor(.red, appearance: nil).cgColor)
        context.fill(CGRect(x: 0, y: 0, width: 3, height: 2))
        let image = context.makeImage()!
        let filtered = ContentFilter.monochrome.apply(to: image)
        XCTAssertEqual(filtered.width, 3)
        XCTAssertEqual(filtered.height, 2)
        XCTAssertEqual(filtered.colorSpace?.name, space.name)
        let data = filtered.dataProvider!.data! as Data
        XCTAssertEqual(data[0], data[1])
        XCTAssertEqual(data[1], data[2])
        XCTAssertTrue(ContentFilter.none.apply(to: image) === image)
    }
    #endif
}
