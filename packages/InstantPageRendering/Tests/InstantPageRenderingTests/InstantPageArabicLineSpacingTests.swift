import Cocoa
import XCTest
import Postbox
import TelegramCore
import InAppSettings
@testable import InstantPageRendering

final class InstantPageArabicLineSpacingTests: XCTestCase {
    private let arabic = "ده كلام تجربة عشان نشوف المسافة بين السطور العربي في تليجرام الماك. الكلام هنا عربي بس، من غير أي كلمة إنجليزي ولا أرقام، وطويل كفاية إنه ينزل على أكتر من سطر جوه الفقاعة، فلو السطور لازقة في بعض هيبان على طول."
    private let arabicSecond = "والفقرة دي تانية، عشان نقارن المسافة بين فقرتين بالمسافة بين سطرين جوه نفس الفقرة، ونشوف الفرق بعينينا."
    private let english = "This is a test paragraph in English to compare the spacing between wrapped lines in rich messages, long enough to wrap several times at this width."

    private func layout(_ paragraphs: [String], rtl: Bool, fontSize: CGFloat) -> InstantPageV2Layout {
        let base = instantPageThemeForType(.light, settings: InstantViewAppearance.defaultSettings)
        let categories = base.textCategories
        let paragraph = InstantPageTextAttributes(font: InstantPageFont(style: .sans, size: fontSize, lineSpacingFactor: 0.8), color: .black)
        let theme = InstantPageTheme(type: .light, pageBackgroundColor: .white, textCategories: InstantPageTextCategories(kicker: categories.kicker, header: categories.header, subheader: categories.subheader, paragraph: paragraph, caption: categories.caption, credit: categories.credit, table: categories.table, article: categories.article), serif: false, codeBlockBackgroundColor: .gray, linkColor: .blue, textHighlightColor: .blue, linkHighlightColor: .blue, markerColor: .yellow, panelBackgroundColor: .gray, panelHighlightedBackgroundColor: .gray, panelPrimaryColor: .black, panelSecondaryColor: .gray, panelAccentColor: .blue, tableBorderColor: .gray, tableHeaderColor: .gray, controlColor: .blue, imageTintColor: nil, overlayPanelColor: .white, separatorColor: .gray, quoteAccentColor: .blue)
        let page = InstantPage(blocks: paragraphs.map { .paragraph(.plain($0)) }, media: [:], isComplete: true, rtl: rtl, url: "", views: nil)
        let content = TelegramMediaWebpageLoadedContent(url: "", displayUrl: "", hash: 0, type: nil, websiteName: nil, title: nil, text: nil, embedUrl: nil, embedType: nil, embedSize: nil, duration: nil, author: nil, isMediaLargeByDefault: nil, imageIsVideoCover: false, image: nil, file: nil, story: nil, attributes: [], instantPage: page)
        let webpage = TelegramMediaWebpage(webpageId: MediaId(namespace: 0, id: 0), content: .Loaded(content))
        return layoutInstantPageV2(webpage: webpage, instantPage: page, boundingWidth: 300, horizontalInset: 0, theme: theme)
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
        let metrics = instantPageArabicScriptLineMetrics(NSAttributedString(string: english, attributes: [.font: font]), font: font, lineAdvance: 19, ascent: font.ascender, descent: -font.descender)
        XCTAssertEqual(metrics, .none)
        XCTAssertGreaterThan(lines.count, 2)
        XCTAssertEqual(Set(pitches(lines)).count, 1)
        XCTAssertLessThan(pitches(lines)[0], 21)
    }
}
