import XCTest
import LoomCore
#if canImport(AppKit)
import AppKit
#endif
import ColorPalette
import ThemeSettings
import TelegramIconsTheme
@testable import TelegramThemeShare
import LoomUI; import Colors; import FoundationUtils

final class ThemeImageDrawingTests: XCTestCase {
#if canImport(AppKit)
    static func pixelBytes(of image: CGImage) -> Data {
        guard let providerData = image.dataProvider?.data as Data? else { return Data() }
        let rowBytes = image.width * ((image.bitsPerPixel + 7) / 8)
        let stride = image.bytesPerRow
        if stride == rowBytes && providerData.count == rowBytes * image.height {
            return providerData
        }
        var compact = Data()
        compact.reserveCapacity(rowBytes * image.height)
        for y in 0 ..< image.height {
            let start = y * stride
            let end = min(start + rowBytes, providerData.count)
            if start < end {
                compact.append(providerData[start ..< end])
            }
        }
        return compact
    }

    static func makeMask(_ size: CGSize) -> CGImage {
        LoomRaster.image(in: size.bounds, scale: System.backingScale, flipped: false, space: deviceColorSpace, draw: { ctx in
            ctx.clear(size.bounds)
            ctx.setFillColor(PlatformColor.white.cgColor)
            ctx.fill(size.bounds.insetBy(dx: 3, dy: 3))
        })!
    }
#else
    static func pixelBytes(of image: LoomPixelImage) -> Data {
        Data((0 ..< image.height).flatMap { image.pixels[$0 * image.bytesPerRow ..< $0 * image.bytesPerRow + image.width * 4] })
    }

    static func makeMask(_ size: CGSize) -> LoomPixelImage {
        var drawing = LoomPictureDrawing(size: size, scale: System.backingScale, space: deviceColorSpace)
        drawing.fill(size.bounds.insetBy(dx: 3, dy: 3), PlatformColor.white.cgColor)
        return drawing.image()!
    }
#endif

    func testUnmodifiedIconKeepsItsBackingImageOnlyAtMatchingBounds() {
        let previousScale = System.backingScale
        defer { System.updateScaleFactor(previousScale) }
        for scale: CGFloat in [1, 2] {
            System.updateScaleFactor(scale)
            let size = CGSize(width: 13, height: 13)
            let icon = Self.makeMask(size)
            XCTAssertTrue(generateShapeImage(size, icon: icon, placement: .fill) === icon)
            XCTAssertTrue(generateShapeImage(size, icon: icon) === icon)
            XCTAssertFalse(generateShapeImage(size, icon: icon, placement: .inset(1)) === icon)
            XCTAssertFalse(generateShapeImage(size, icon: icon, rotated: true) === icon)
            XCTAssertFalse(generateShapeImage(size, icon: icon, scale: 3 - scale) === icon)
        }
    }

    func testRotatedIconsAndMasksKeepTheirOrientation() {
        let savedScale = System.backingScale
        defer { System.updateScaleFactor(savedScale) }
        for scale: CGFloat in [1, 2] {
            System.updateScaleFactor(scale)
            let size = CGSize(width: 20, height: 20)
            #if canImport(AppKit)
            let icon = LoomRaster.image(in: size.bounds, scale: System.backingScale, flipped: false, space: deviceColorSpace, draw: { context in
                context.clear(size.bounds)
                context.setFillColor(PlatformColor.white.cgColor)
                context.fillEllipse(in: CGRect(x: 2, y: 4, width: 10, height: 7))
            })!
            let expected = LoomRaster.image(in: size.bounds, scale: System.backingScale, flipped: true, space: deviceColorSpace, draw: { context in
                context.clear(size.bounds)
                context.draw(icon, in: size.bounds)
            })!
            #else
            var drawing = LoomPictureDrawing(size: size, scale: System.backingScale, space: deviceColorSpace)
            drawing.fillEllipse(CGRect(x: 2, y: 4, width: 10, height: 7), PlatformColor.white.cgColor)
            let icon = drawing.image()!
            var mirrored = LoomPictureDrawing(size: size, scale: System.backingScale, space: deviceColorSpace)
            mirrored.mirror(vertically: true)
            mirrored.draw(icon, in: size.bounds)
            let expected = mirrored.image()!
            #endif
            let shape = generateShapeImage(size, icon: icon, rotated: true)
            let mask = generateMaskedFillImage(size, mask: icon, color: .white, rotated: true)
            XCTAssertEqual(Self.pixelBytes(of: shape), Self.pixelBytes(of: expected))
            XCTAssertEqual(Self.pixelBytes(of: mask), Self.pixelBytes(of: expected))
        }
    }
}
