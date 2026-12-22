import XCTest
@testable import SettingsUI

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
}
