import XCTest
import AppKit
import ColorPalette
import ThemeSettings
import TelegramIconsTheme
@testable import TelegramThemeShare
import LoomAppKit; import Colors; import FoundationUtils

final class ThemeImageDrawingTests: XCTestCase {
    private static func pixelBytes(of image: CGImage) -> Data {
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

    private static func makeMask(_ size: CGSize) -> CGImage {
        LoomRaster.image(in: size.bounds, scale: System.backingScale, flipped: false, space: deviceColorSpace, draw: { ctx in
            ctx.clear(size.bounds)
            ctx.setFillColor(PlatformColor.white.cgColor)
            ctx.fill(size.bounds.insetBy(dx: 3, dy: 3))
        })!
    }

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
            let icon = LoomRaster.image(in: size.bounds, scale: System.backingScale, flipped: false, space: deviceColorSpace, draw: { context in
                context.clear(size.bounds)
                context.setFillColor(PlatformColor.white.cgColor)
                context.fillEllipse(in: CGRect(x: 2, y: 4, width: 10, height: 7))
            })!
            let expected = LoomRaster.image(in: size.bounds, scale: System.backingScale, flipped: true, space: deviceColorSpace, draw: { context in
                context.clear(size.bounds)
                context.draw(icon, in: size.bounds)
            })!
            let shape = generateShapeImage(size, icon: icon, rotated: true)
            let mask = generateMaskedFillImage(size, mask: icon, color: .white, rotated: true)
            XCTAssertEqual(Self.pixelBytes(of: shape), Self.pixelBytes(of: expected))
            XCTAssertEqual(Self.pixelBytes(of: mask), Self.pixelBytes(of: expected))
        }
    }

    func testSharedDrawingHelpersPreserveGeometryAndPixelsAcrossScales() {
        let savedScale = System.backingScale
        defer { System.updateScaleFactor(savedScale) }

        for scale: CGFloat in [1.0, 2.0] {
            System.updateScaleFactor(scale)
            let mask = Self.makeMask(NSMakeSize(16, 16))
            for palette in [dayClassicPalette, darkPalette, monochromePalette, monochromeDarkPalette] {
                let circleExpected = LoomRaster.image(in: NSMakeSize(30, 30).bounds, scale: System.backingScale, flipped: false, space: deviceColorSpace, draw: { [size = NSMakeSize(30, 30)] ctx in
                    ctx.clear(size.bounds)
                    ctx.setFillColor(palette.accent.cgColor)
                    ctx.fillEllipse(in: size.bounds)
                    ctx.draw(mask, in: size.bounds.focus(mask.backingSize))
                })!
                let circleActual = generateShapeImage(NSMakeSize(30, 30), fill: .circle(palette.accent), icon: mask)
                XCTAssertEqual(circleActual.width, Int(30 * scale))
                XCTAssertEqual(Self.pixelBytes(of: circleActual), Self.pixelBytes(of: circleExpected))

                let ringExpected = LoomRaster.image(in: NSMakeSize(22, 22).bounds, scale: System.backingScale, flipped: false, space: deviceColorSpace, draw: { [size = NSMakeSize(22, 22)] ctx in
                    ctx.clear(size.bounds)
                    ctx.setStrokeColor(palette.grayText.withAlphaComponent(0.7).cgColor)
                    ctx.setLineWidth(1.0)
                    ctx.strokeEllipse(in: NSMakeRect(1, 1, size.width - 2, size.height - 2))
                })!
                let ringActual = generateShapeImage(NSMakeSize(22, 22), fill: .strokedCircle(palette.grayText.withAlphaComponent(0.7)))
                XCTAssertEqual(Self.pixelBytes(of: ringActual), Self.pixelBytes(of: ringExpected))

                let cutoutExpected = LoomRaster.image(in: mask.backingSize.bounds, scale: System.backingScale, flipped: false, space: deviceColorSpace, draw: { [size = mask.backingSize] ctx in
                    let rect = CGRect(origin: .zero, size: size)
                    ctx.clear(rect)
                    ctx.setFillColor(palette.accent.cgColor)
                    ctx.fillEllipse(in: rect.insetBy(dx: 2, dy: 2))
                    ctx.clip(to: rect, mask: mask)
                    ctx.clear(rect)
                })!
                let cutoutActual = generateShapeImage(mask.backingSize, fill: .circle(palette.accent, inset: 2, cutout: mask))
                XCTAssertEqual(Self.pixelBytes(of: cutoutActual), Self.pixelBytes(of: cutoutExpected))

                let maskedExpected = LoomRaster.image(in: NSMakeSize(24, 24).bounds, scale: System.backingScale, flipped: false, space: deviceColorSpace, draw: { [size = NSMakeSize(24, 24)] ctx in
                    ctx.clear(size.bounds)
                    ctx.clip(to: size.bounds, mask: mask)
                    ctx.setFillColor(palette.accent.cgColor)
                    ctx.fill(size.bounds)
                })!
                let maskedActual = generateMaskedFillImage(NSMakeSize(24, 24), mask: mask, color: palette.accent)
                XCTAssertEqual(Self.pixelBytes(of: maskedActual), Self.pixelBytes(of: maskedExpected))

                let patternExpected = LoomRaster.image(in: mask.size.bounds, scale: System.backingScale, flipped: false, space: deviceColorSpace, draw: { [size = mask.size] ctx in
                    ctx.clear(size.bounds)
                    ctx.setFillColor(PlatformColor.black.cgColor)
                    ctx.fill(size.bounds)
                    ctx.clip(to: size.bounds, mask: mask)
                    ctx.clear(size.bounds)
                    ctx.setFillColor(PlatformColor.black.withAlphaComponent(0.5).cgColor)
                    ctx.fill(size.bounds)
                })!
                let patternActual = generateDarkPatternMask(mask, intensity: 0.5)
                XCTAssertEqual(Self.pixelBytes(of: patternActual), Self.pixelBytes(of: patternExpected))
            }
        }
    }
}
