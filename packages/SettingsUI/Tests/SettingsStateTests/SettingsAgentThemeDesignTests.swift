import Foundation
import SettingsState
import XCTest

final class SettingsAgentThemeDesignTests: XCTestCase {
    private func design(accent: UInt32? = 0x00aaff, bubbles: [UInt32] = [], tint: SettingsAgentThemeTint = .soft,
                        dark: Bool = false, classic: Bool = false, tinted: Bool = false,
                        colors: [String: UInt32] = [:]) -> SettingsAgentThemeDesign {
        let spec = SettingsAgentNewTheme(name: "Sky", base: nil, dark: nil, accent: accent, bubbles: bubbles,
                                         tint: tint, wallpaper: "gradient", colors: colors)
        return SettingsAgentThemeDesign(spec, baseAccent: 0xffee00, dark: dark, classic: classic, tinted: tinted)
    }

    func testLightThemeUsesAdjustedAccentForBubblesAndGradient() {
        let light = design()
        XCTAssertEqual(light.accent, 0x0094e0)
        XCTAssertEqual(light.bubbles, [0x008bc0, 0x1670c4])
        XCTAssertEqual(light.wallpaper, [0xceeff7, 0xb9def3, 0xcfe4fc, 0xc4d0f4])
        XCTAssertEqual(design(tint: .neutral).wallpaper, [0xdaecf0, 0xc7dbe7, 0xd7e3f0, 0xc9d1e5])
    }

    func testDarkThemeMapsSaturatedBlueIntoGamut() {
        let dark = design(accent: 0x0000ff, tint: .rich, dark: true)
        XCTAssertEqual(dark.accent, 0x588cff)
        XCTAssertEqual(dark.bubbles, [0x215aa2, 0x36408f])
        XCTAssertEqual(dark.wallpaper, [0x013249, 0x0a203a, 0x1d254d, 0x19132e])
        XCTAssertEqual(dark.text("", colors: [("gray", 0.5)]) { ($0, $0, $0, 1) }, "gray = #768094\n")
    }

    func testDefaultAndClassicThemesDoNotSynthesizeBubbles() {
        let inherited = design(accent: nil)
        XCTAssertEqual(inherited.accent, 0xffee00)
        XCTAssertTrue(inherited.bubbles.isEmpty)
        XCTAssertTrue(design(classic: true).bubbles.isEmpty)
        XCTAssertEqual(design(bubbles: [0xffffff, 0x444444, 0xbcbcbb, 0x8e56a7], classic: true).bubbles,
                       [0xffffff, 0x444444, 0x80807f, 0x8e56a7])
    }

    func testOnlyConvertibleMidtoneGraysAreTintedBeforeSortedOverrides() {
        let soft = design(tinted: true, colors: ["text": 0xab00cdef, "background": 0x55])
        XCTAssertFalse(soft.usePaletteTint)
        let text = soft.text("name = Sky\n", colors: [("background", 0), ("label", 1), ("red", 2), ("white", 3), ("black", 4), ("skip", 5)]) {
            switch $0 {
            case 0: return (0.5, 0.5, 0.5, 0.125)
            case 1: return (0.5, 0.5, 0.5, 0.999)
            case 2: return (1, 0, 0, 1)
            case 3: return (1, 1, 1, 1)
            case 4: return (0, 0, 0, 1)
            default: return nil
            }
        }
        XCTAssertEqual(text, "name = Sky\nbackground = #7a8187:0.125\nlabel = #7a8187\nbackground = #000055\ntext = #00cdef\n")
    }

    func testNeutralAndPaletteTintSkipConversionsButApplyOverrides() {
        for tint in [SettingsAgentThemeTint.neutral, .rich] {
            let theme = design(tint: tint, tinted: true, colors: ["accent": 0x00aaff])
            XCTAssertEqual(theme.usePaletteTint, tint == .rich)
            let text = theme.text("", colors: [("gray", 0)]) { _ in
                XCTFail("Should not request sRGB components")
                return nil
            }
            XCTAssertEqual(text, "accent = #00aaff\n")
        }
    }

    private let samples: [UInt32] = {
        let levels: [UInt32] = [0, 51, 102, 153, 204, 255]
        return levels.flatMap { r in levels.flatMap { g in levels.map { b in r << 16 | g << 8 | b } } }
    }()

    private func contrast(_ first: UInt32, _ second: UInt32) -> Double {
        func luminance(_ color: UInt32) -> Double {
            zip([16, 8, 0], [0.2126, 0.7152, 0.0722]).reduce(0) { sum, channel in
                let value = Double(color >> channel.0 & 0xFF) / 255
                return sum + channel.1 * (value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4))
            }
        }
        let (a, b) = (luminance(first), luminance(second))
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    func testAnyAccentStaysReadableOnItsBackground() {
        for sample in samples {
            XCTAssertGreaterThan(contrast(design(accent: sample).accent, 0xffffff), 3, String(sample, radix: 16))
            XCTAssertGreaterThan(contrast(design(accent: sample, dark: true).accent, 0x18222d), 4, String(sample, radix: 16))
        }
    }

    func testWhiteTextStaysReadableOnBubbles() {
        for sample in samples {
            let light = design(accent: sample).bubbles, dark = design(accent: sample, dark: true).bubbles
            XCTAssertEqual([light.count, dark.count], [2, 2])
            for bubble in light {
                XCTAssertGreaterThan(contrast(bubble, 0xffffff), 3.5, String(sample, radix: 16))
            }
            for bubble in dark {
                XCTAssertGreaterThan(contrast(bubble, 0xffffff), 6, String(sample, radix: 16))
            }
            let chosen = design(bubbles: [sample]).bubbles
            XCTAssertEqual(chosen.count, 1)
            if chosen != [sample] {
                XCTAssertGreaterThan(contrast(chosen[0], 0xffffff), 3.5, String(sample, radix: 16))
            }
        }
    }

    func testWallpaperHasFourStopsThatKeepTextReadable() {
        for tint in [SettingsAgentThemeTint.neutral, .soft, .rich] {
            for sample in samples {
                let light = design(accent: sample, tint: tint).wallpaper, dark = design(accent: sample, tint: tint, dark: true).wallpaper
                XCTAssertEqual([light.count, dark.count], [4, 4])
                XCTAssertTrue(light.allSatisfy { contrast($0, 0) > 12 }, String(sample, radix: 16))
                XCTAssertTrue(dark.allSatisfy { contrast($0, 0xffffff) > 12 }, String(sample, radix: 16))
            }
        }
    }

    func testBlackWhiteAndGrayAccentsStayGray() {
        for (accent, light, dark) in [(0x000000, 0x5d5d5d, 0x929292), (0xffffff, 0x8c8c8c, 0xcacaca), (0x808080, 0x808080, 0x929292)] as [(UInt32, UInt32, UInt32)] {
            XCTAssertEqual(design(accent: accent).accent, light)
            XCTAssertEqual(design(accent: accent, dark: true).accent, dark)
            XCTAssertEqual(design(accent: accent, tint: .rich).wallpaper, [0xe8e8e8, 0xd7d7d7, 0xe1e1e1, 0xd1d1d1])
            XCTAssertEqual(design(accent: accent, tint: .rich, dark: true).wallpaper, [0x2e2e2e, 0x1f1f1f, 0x292929, 0x181818])
        }
    }

    func testInvalidColorsAreIgnoredOrClamped() {
        XCTAssertEqual(design(accent: 0xff00aaff).accent, 0x0094e0)
        XCTAssertEqual(design(accent: 0xff00aaff).wallpaper, design().wallpaper)
        for value: CGFloat in [-.infinity, -0.5, 1.5, .infinity] {
            XCTAssertEqual(design().text("", colors: [("gray", value)]) { ($0, $0, $0, 1) }, "")
        }
        XCTAssertEqual(design().text("", colors: []) { (_: Int) in nil }, "")
    }
}
