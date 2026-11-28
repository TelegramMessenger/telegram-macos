import XCTest
import AppKit
@testable import ColorPalette

final class MonochromePaletteTests: XCTestCase {
    private func components(_ color: NSColor) -> (CGFloat, CGFloat, CGFloat) {
        let rgb = color.usingColorSpace(.deviceRGB) ?? color
        return (rgb.redComponent, rgb.greenComponent, rgb.blueComponent)
    }

    private func isGray(_ color: NSColor) -> Bool {
        let (red, green, blue) = components(color)
        return abs(red - green) < 0.004 && abs(green - blue) < 0.004
    }

    private func keepsHue(_ label: String) -> Bool {
        let name = label.lowercased()
        return name.contains("red") || name.contains("green") || name.contains("destructive") || name.contains("constructive")
    }

    private func coloredFields(_ palette: ColorPalette) -> [String] {
        var result: [String] = []
        for child in Mirror(reflecting: palette).children {
            guard let label = child.label, !keepsHue(label) else {
                continue
            }
            if let color = child.value as? NSColor, !isGray(color) {
                result.append(label)
            }
            if let colors = child.value as? [NSColor], colors.contains(where: { !isGray($0) }) {
                result.append(label)
            }
        }
        return result
    }

    func testBuiltinThemesResolveToTheMonochromePalettes() {
        XCTAssertEqual(TelegramBuiltinTheme(rawValue: "monochrome"), .monochrome)
        XCTAssertEqual(TelegramBuiltinTheme(rawValue: "monochromeDark"), .monochromeDark)
        XCTAssertEqual(TelegramBuiltinTheme(rawValue: TelegramBuiltinTheme.monochrome.rawValue), .monochrome)
        XCTAssertEqual(TelegramBuiltinTheme(rawValue: TelegramBuiltinTheme.monochromeDark.rawValue), .monochromeDark)
        XCTAssertTrue(TelegramBuiltinTheme.monochrome.palette === monochromePalette)
        XCTAssertTrue(TelegramBuiltinTheme.monochromeDark.palette === monochromeDarkPalette)
        XCTAssertTrue(TelegramBuiltinTheme.monochrome.isMonochrome)
        XCTAssertTrue(TelegramBuiltinTheme.monochromeDark.isMonochrome)
        XCTAssertFalse(TelegramBuiltinTheme.dayClassic.isMonochrome)
        XCTAssertFalse(TelegramBuiltinTheme.system.isMonochrome)
    }

    func testPalettesDescribeTheirOwnVariant() {
        XCTAssertFalse(monochromePalette.isDark)
        XCTAssertTrue(monochromeDarkPalette.isDark)
        XCTAssertEqual(monochromePalette.parent, .monochrome)
        XCTAssertEqual(monochromeDarkPalette.parent, .monochromeDark)
        XCTAssertEqual(monochromePalette.name, TelegramBuiltinTheme.monochrome.rawValue)
        XCTAssertEqual(monochromeDarkPalette.name, TelegramBuiltinTheme.monochromeDark.rawValue)
        XCTAssertTrue(monochromePalette.accentList.isEmpty)
        XCTAssertTrue(monochromeDarkPalette.accentList.isEmpty)
        XCTAssertTrue(monochromePalette.withoutAccentColor() === monochromePalette)
        XCTAssertTrue(monochromeDarkPalette.withUpdatedName(monochromeDarkPalette.name).withoutAccentColor() === monochromeDarkPalette)
    }

    func testOnlyRedAndGreenKeepAHue() {
        XCTAssertEqual(coloredFields(monochromePalette), [])
        XCTAssertEqual(coloredFields(monochromeDarkPalette), [])
        XCTAssertFalse(isGray(monochromePalette.redUI))
        XCTAssertFalse(isGray(monochromeDarkPalette.greenUI))
    }

    private func contrast(_ lhs: NSColor, _ rhs: NSColor) -> CGFloat {
        func luminance(_ color: NSColor) -> CGFloat {
            let (red, green, blue) = components(color)
            func linear(_ value: CGFloat) -> CGFloat {
                return value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }
        let (a, b) = (luminance(lhs), luminance(rhs))
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    func testForegroundOnTheAccentIsReadable() {
        for palette in [monochromePalette, monochromeDarkPalette] {
            XCTAssertEqual(palette.underSelectedColor.argb, palette.background.argb, palette.name)
            XCTAssertGreaterThanOrEqual(contrast(palette.underSelectedColor, palette.accent), 7, palette.name)
            XCTAssertGreaterThanOrEqual(contrast(palette.underSelectedColor, palette.accentSelect), 7, palette.name)
            XCTAssertEqual(palette.accent.argb, palette.text.argb, palette.name)
        }
        for palette in [whitePalette, dayClassicPalette, nightAccentPalette, darkPalette] {
            XCTAssertEqual(palette.underSelectedColor.argb, 0xffffffff, palette.name)
        }
    }

    func testListSelectionKeepsTheNormalText() {
        for palette in [monochromePalette, monochromeDarkPalette] {
            XCTAssertEqual(palette.listSelectionText.argb, palette.text.argb, palette.name)
            XCTAssertGreaterThanOrEqual(contrast(palette.listSelectionText, palette.listSelectionBackground), 7, palette.name)
            XCTAssertGreaterThanOrEqual(contrast(palette.listSelectionGrayText, palette.listSelectionBackground), 4.5, palette.name)
            XCTAssertGreaterThanOrEqual(contrast(palette.grayText, palette.elevatedBackground), 4.5, palette.name)
            XCTAssertTrue(isGray(palette.listSelectionBackground), palette.name)
        }
        XCTAssertNotEqual(monochromeDarkPalette.elevatedBackground.argb, monochromeDarkPalette.background.argb)
        for palette in [whitePalette, dayClassicPalette, nightAccentPalette, darkPalette] {
            XCTAssertEqual(palette.listSelectionBackground.argb, palette.accentSelect.argb, palette.name)
            XCTAssertEqual(palette.listSelectionText.argb, palette.underSelectedColor.argb, palette.name)
            if palette.isDark {
                XCTAssertGreaterThan(contrast(palette.elevatedBackground, .black), contrast(palette.background, .black), palette.name)
            } else {
                XCTAssertEqual(palette.elevatedBackground.argb, palette.background.argb, palette.name)
            }
        }
    }

    func testForegroundOnAForeignAccentFollowsTheFill() {
        let periwinkle = nightAccentPalette.withAccentColor(PaletteAccentColor(NSColor(0xb4c0ff)))
        XCTAssertFalse(periwinkle.parent.isMonochrome)
        XCTAssertEqual(periwinkle.underSelectedColor.argb, 0xff000000)
        XCTAssertEqual(nightAccentPalette.withAccentColor(PaletteAccentColor(NSColor(0x3e88f7))).underSelectedColor.argb, 0xffffffff)
        XCTAssertEqual(dayClassicPalette.onFillColor(NSColor(0xffd54f)).argb, 0xff000000)
        XCTAssertEqual(dayClassicPalette.onFillColor(NSColor(0x0088ff)).argb, 0xffffffff)
    }

    func testMonochromeIntroOrderAndBadge() {
        let palettes = [dayClassicPalette, whitePalette, nightAccentPalette, systemPalette, monochromeDarkPalette]
        let pending = MonochromeThemeIntro.isPending(tried: false, currentIsMonochrome: false)
        XCTAssertTrue(pending)
        let ordered = MonochromeThemeIntro.ordered(palettes, pending: pending, isMonochrome: { $0.parent.isMonochrome })
        XCTAssertTrue(ordered.first === monochromeDarkPalette)
        XCTAssertEqual(ordered.dropFirst().map(\.name), [dayClassicPalette, whitePalette, nightAccentPalette, systemPalette].map(\.name))
        XCTAssertFalse(MonochromeThemeIntro.isPending(tried: true, currentIsMonochrome: false))
        XCTAssertFalse(MonochromeThemeIntro.isPending(tried: false, currentIsMonochrome: true))
        let normal = MonochromeThemeIntro.ordered(palettes, pending: false, isMonochrome: { $0.parent.isMonochrome })
        XCTAssertEqual(normal.map(\.name), palettes.map(\.name))
        let withoutMonochrome = Array(palettes.dropLast())
        XCTAssertEqual(MonochromeThemeIntro.ordered(withoutMonochrome, pending: true, isMonochrome: { $0.parent.isMonochrome }).map(\.name), withoutMonochrome.map(\.name))
    }

    func testNoPureBlackOrWhiteSurfacesOrText() {
        for palette in [monochromePalette, monochromeDarkPalette] {
            for color in [palette.background, palette.listBackground, palette.chatBackground, palette.text, palette.accent, palette.bubbleBackground_incoming] + palette.bubbleBackground_outgoing {
                XCTAssertNotEqual(color.argb, 0xff000000, palette.name)
                XCTAssertNotEqual(color.argb, 0xffffffff, palette.name)
            }
        }
    }

    func testTextTiersKeepTheirContrast() {
        for palette in [monochromePalette, monochromeDarkPalette] {
            let primary = contrast(palette.text, palette.background)
            XCTAssertGreaterThanOrEqual(primary, 7, palette.name)
            XCTAssertLessThanOrEqual(primary, 15, palette.name)
            XCTAssertGreaterThanOrEqual(contrast(palette.grayText, palette.background), 4.5, palette.name)
            XCTAssertGreaterThanOrEqual(contrast(palette.listGrayText, palette.listBackground), 4.5, palette.name)
            XCTAssertGreaterThanOrEqual(contrast(palette.grayTextBubble_incoming, palette.bubbleBackground_incoming), 4.5, palette.name)
            XCTAssertGreaterThanOrEqual(contrast(palette.grayTextBubble_outgoing, palette.bubbleBackground_outgoing[0]), 4.5, palette.name)
            XCTAssertGreaterThanOrEqual(contrast(palette.textBubble_outgoing, palette.bubbleBackground_outgoing[0]), 7, palette.name)
            XCTAssertGreaterThanOrEqual(contrast(palette.redUI, palette.background), 4.3, palette.name)
            XCTAssertGreaterThanOrEqual(contrast(.white, palette.redUI), 3, palette.name)
        }
    }

    func testAvatarColorsStayDistinct() {
        for palette in [monochromePalette, monochromeDarkPalette] {
            let bottoms = (0 ..< 7).map { palette.peerColors($0).bottom.argb }
            XCTAssertEqual(Set(bottoms).count, 7, palette.name)
        }
    }
}
