import Colors
import Cocoa
import XCTest
import Postbox
import TelegramCore
import InAppSettings
@testable import InstantPageRendering

final class InstantPageArabicLineSpacingTests: XCTestCase {
    private let arabic = "ده كلام تجربة عشان نشوف المسافة بين السطور العربي في تليجرام الماك. الكلام هنا عربي بس، من غير أي كلمة إنجليزي ولا أرقام، وطويل كفاية إنه ينزل على أكتر من سطر جوه الفقاعة، فلو السطور لازقة في بعض هيبان على طول."
    private let english = "This is a test paragraph in English to compare the spacing between wrapped lines in rich messages, long enough to wrap several times at this width."

    private func layout(_ paragraphs: [String], rtl: Bool, fontSize: CGFloat) -> InstantPageV2Layout {
        let base = instantPageThemeForType(.light, settings: InstantViewAppearance.defaultSettings)
        let categories = base.textCategories
        let paragraph = InstantPageTextAttributes(font: InstantPageFont(style: .sans, size: fontSize, lineSpacingFactor: 0.8), color: .black)
        let theme = InstantPageTheme(type: .light, pageBackgroundColor: .white, textCategories: InstantPageTextCategories(kicker: categories.kicker, header: categories.header, subheader: categories.subheader, paragraph: paragraph, caption: categories.caption, credit: categories.credit, table: categories.table, article: categories.article), serif: false, codeBlockBackgroundColor: PlatformColor(white: 0.5, alpha: 1), linkColor: PlatformColor(0x0000ff), textHighlightColor: PlatformColor(0x0000ff), linkHighlightColor: PlatformColor(0x0000ff), markerColor: PlatformColor(0xffff00), panelBackgroundColor: PlatformColor(white: 0.5, alpha: 1), panelHighlightedBackgroundColor: PlatformColor(white: 0.5, alpha: 1), panelPrimaryColor: .black, panelSecondaryColor: PlatformColor(white: 0.5, alpha: 1), panelAccentColor: PlatformColor(0x0000ff), tableBorderColor: PlatformColor(white: 0.5, alpha: 1), tableHeaderColor: PlatformColor(white: 0.5, alpha: 1), controlColor: PlatformColor(0x0000ff), imageTintColor: nil, overlayPanelColor: .white, separatorColor: PlatformColor(white: 0.5, alpha: 1), quoteAccentColor: PlatformColor(0x0000ff))
        return instantPageTestLayout(paragraphs.map { .paragraph(.plain($0)) }, rtl: rtl, width: 300.0, theme: theme)
    }

    private func baselines(_ layout: InstantPageV2Layout) -> [[CGFloat]] {
        return layout.items.compactMap { item -> [CGFloat]? in
            guard case let .text(text) = item else { return nil }
            return text.textItem.lines.map { text.frame.minY + $0.frame.maxY }
        }
    }

    private func pitches(_ baselines: [CGFloat]) -> [CGFloat] {
        return zip(baselines.dropFirst(), baselines).map { $0 - $1 }
    }

    func testArabicLinesGetTheirScriptLineHeightEvenly() throws {
        for size: CGFloat in [13, 15, 17] {
            let paragraphs = baselines(layout([arabic], rtl: true, fontSize: size))
            let lines = try XCTUnwrap(paragraphs.first)
            XCTAssertGreaterThan(lines.count, 2)
            let font = NSFont.systemFont(ofSize: size)
            let text = arabic as NSString
            let scriptFont = CTFontCreateForString(font as CTFont, text, CFRange(location: 0, length: 1))
            let scriptLineHeight = CTFontGetAscent(scriptFont) + CTFontGetDescent(scriptFont)
            let linePitches = pitches(lines)
            XCTAssertEqual(Set(linePitches).count, 1, "size \(size): \(linePitches)")
            XCTAssertGreaterThanOrEqual(linePitches[0], ceil(scriptLineHeight * instantPageArabicScriptLineHeightFactor) - 0.01, "size \(size)")
        }
    }

    func testLatinLinesKeepTheirPitch() throws {
        let lines = try XCTUnwrap(baselines(layout([english], rtl: false, fontSize: 15)).first)
        let font = NSFont.systemFont(ofSize: 15)
        let metrics = instantPageArabicScriptLineMetrics(english, font: font, lineAdvance: 19, ascent: font.ascender, descent: -font.descender)
        XCTAssertEqual(metrics, .none)
        XCTAssertGreaterThan(lines.count, 2)
        XCTAssertEqual(Set(pitches(lines)).count, 1)
        XCTAssertLessThan(pitches(lines)[0], 21)
    }
}
