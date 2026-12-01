import XCTest
import AppKit
@testable import ColorPalette

final class ContentFilterTests: XCTestCase {
    private func components(_ color: NSColor) -> [Double] {
        let rgb = color.usingColorSpace(.sRGB)!
        return [Double(rgb.redComponent), Double(rgb.greenComponent), Double(rgb.blueComponent), Double(rgb.alphaComponent)]
    }

    func testIdentityLeavesColorsAndPixelsAlone() {
        let color = NSColor(srgbRed: 0.2, green: 0.4, blue: 0.9, alpha: 0.5)
        XCTAssertTrue(ContentFilter.none.isIdentity)
        XCTAssertTrue(ContentFilter.none.apply(color) === color)
        var pixels: [UInt8] = [10, 20, 30, 255]
        pixels.withUnsafeMutableBytes { ContentFilter.none.applyBGRA($0.baseAddress!, width: 1, height: 1, bytesPerRow: 4) }
        XCTAssertEqual(pixels, [10, 20, 30, 255])
    }

    func testMonochromeTurnsColorsIntoTheirLuma() {
        let red = components(ContentFilter.monochrome.apply(NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 0.7)))
        XCTAssertEqual(red[0], 0.299, accuracy: 0.002)
        XCTAssertEqual(red[1], 0.299, accuracy: 0.002)
        XCTAssertEqual(red[2], 0.299, accuracy: 0.002)
        XCTAssertEqual(red[3], 0.7, accuracy: 0.002)
        XCTAssertTrue(ContentFilter.monochrome.removesColor)
    }

    func testMonochromeOnBGRAPixelsKeepsPremultipliedAlpha() {
        var pixels: [UInt8] = [
            0, 0, 255, 255,
            0, 255, 0, 255,
            255, 0, 0, 255,
            20, 40, 60, 128
        ]
        pixels.withUnsafeMutableBytes { ContentFilter.monochrome.applyBGRA($0.baseAddress!, width: 4, height: 1, bytesPerRow: 16) }
        XCTAssertEqual(pixels, [76, 76, 76, 255, 150, 150, 150, 255, 29, 29, 29, 255, 44, 44, 44, 128])
    }

    func testBitmapLayoutsPickTheirChannelOrderAndUnknownOnesAreRefused() {
        var rgba: [UInt8] = [255, 0, 0, 255]
        let handled = rgba.withUnsafeMutableBytes {
            ContentFilter.monochrome.apply($0.baseAddress!, width: 1, height: 1, bytesPerRow: 4, bitsPerPixel: 32, bitsPerComponent: 8, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue))
        }
        XCTAssertTrue(handled)
        XCTAssertEqual(rgba, [76, 76, 76, 255])
        var wide: [UInt8] = Array(repeating: 200, count: 8)
        let refused = wide.withUnsafeMutableBytes {
            ContentFilter.monochrome.apply($0.baseAddress!, width: 1, height: 1, bytesPerRow: 8, bitsPerPixel: 64, bitsPerComponent: 16, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue))
        }
        XCTAssertFalse(refused)
        XCTAssertEqual(wide, Array(repeating: 200, count: 8))
    }

    func testPartialSaturationAndTintBuildTheExpectedMatrix() {
        let half = ContentFilter(saturation: 0.5)
        let red = components(half.apply(NSColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)))
        XCTAssertEqual(red[0], 0.5 + 0.5 * 0.299, accuracy: 0.002)
        XCTAssertEqual(red[1], 0.5 * 0.299, accuracy: 0.002)
        let sepia = ContentFilter(saturation: 0, tint: 0xFF8000)
        XCTAssertFalse(sepia.isIdentity)
        XCTAssertFalse(sepia.removesColor)
        let white = components(sepia.apply(NSColor(srgbRed: 1, green: 1, blue: 1, alpha: 1)))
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
        XCTAssertEqual(ThemeFontFamily.allCases.map(\.rawValue), ["system", "rounded", "serif", "monospaced", "helveticaNeue", "avenirNext"])
        XCTAssertEqual(ThemeFontFamily(rawValue: "serif"), .serif)
    }

    func testImagesKeepTheirSizeAndColorSpace() {
        let space = CGColorSpace(name: CGColorSpace.displayP3)!
        let context = CGContext(data: nil, width: 3, height: 2, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        context.setFillColor(NSColor.systemRed.cgColor)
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
}
