import Colors
import InAppSettings
import XCTest
@testable import InstantPageCore

final class InstantPageThemeTests: XCTestCase {
    func testReaderPaletteKeepsSeparateAccentLinkAndOverlayColors() {
        let cases: [(InstantPageThemeType, UInt32, UInt32, UInt32, UInt32)] = [
            (.light, 0x007ee5, 0x007ee5, 0xffffff, 0xffffff), (.sepia, 0xd19600, 0xd19601, 0xf8f1e2, 0xf8f1e2),
            (.gray, 0x5ac8fa, 0x54b9f8, 0x5a5a5c, 0x5a5a5c), (.dark, 0x5ac8fa, 0x50b6f3, 0x000000, 0x232323)
        ]
        for (type, link, accent, background, overlay) in cases {
            let theme = instantPageThemeForType(type, settings: .defaultSettings)
            XCTAssertEqual([theme.linkColor, theme.panelAccentColor, theme.pageBackgroundColor, theme.overlayPanelColor],
                           [link, accent, background, overlay].map { PlatformColor(rgb: $0) })
            XCTAssertEqual(theme.separatorColor, theme.panelSecondaryColor)
            XCTAssertEqual(theme.quoteAccentColor, theme.textCategories.paragraph.color)
        }
    }

    func testReaderThemeCategoriesKeepSizesAndSerifPreference() {
        for type: InstantPageThemeType in [.light, .sepia, .gray, .dark] {
            let theme = instantPageThemeForType(type, settings: InstantViewAppearance.defaultSettings.with(\.fontSerif, true))
            let categories = theme.textCategories
            let text = [
                categories.kicker, categories.header, categories.subheader, categories.paragraph,
                categories.caption, categories.credit, categories.table, categories.article
            ]
            XCTAssertEqual(text.map { $0.font.size }, [15, 24, 19, 17, 15, 13, 15, 18])
            XCTAssertEqual(text.map { $0.font.lineSpacingFactor }, [0.685, 0.685, 0.685, 1, 1, 1, 1, 1])
            XCTAssertTrue(text.allSatisfy { $0.font.style == .serif })
            XCTAssertEqual(text[0].color, text[3].color)
            XCTAssertEqual(text[4].color, text[5].color)
        }
    }
}
