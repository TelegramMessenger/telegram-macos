import XCTest
import AppKit
import ColorPalette
import ThemeSettings
import TelegramIconsTheme
@testable import TelegramThemeShare
import LoomUI; import Colors; import FoundationUtils

extension ThemeImageDrawingTests {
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
