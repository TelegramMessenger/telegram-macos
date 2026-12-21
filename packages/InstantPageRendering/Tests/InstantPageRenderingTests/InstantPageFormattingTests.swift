import Colors
import Cocoa
import Strings
import InAppSettings
import Postbox
import TelegramCore
import XCTest
@testable import InstantPageRendering

final class InstantPageFormattingTests: XCTestCase {
    func testMarkdownContentKeepsWhitespaceAndAttachmentPolicies() {
        XCTAssertTrue(markdownHasDisplayableContent(.bold(.plain(" "))))
        XCTAssertTrue(markdownIsWhitespaceOnly(.bold(.plain(" "))))
        XCTAssertFalse(markdownHasDisplayableContent(.textCustomEmoji(fileId: 1, alt: "")))
        XCTAssertFalse(markdownIsWhitespaceOnly(.textCustomEmoji(fileId: 1, alt: "")))
        let text: RichText = .concat([.plain("prefix"), .concat([.plain("x"), .plain("y")]), .bold(.plain("z"))])
        XCTAssertEqual(markdownDroppingPrefixLength(7, from: text), .concat([.plain("y"), .bold(.plain("z"))]))
    }

    func testMarkdownLinkOffersWrittenTargetThenNormalizesSameDocumentAnchor() {
        let document = URL(fileURLWithPath: "/tmp/guide.md")
        let target = URL(string: "#intro", relativeTo: document)!
        var offered: [String] = []
        let result = markdownLink(target, documentURL: document) { value in
            offered.append(value)
            return value
        }
        XCTAssertEqual(offered, ["#intro"])
        XCTAssertEqual(result, "#intro")
        XCTAssertEqual(markdownLink(target, documentURL: document, filter: nil), "#intro")
    }

    func testReaderPaletteKeepsSeparateAccentLinkAndOverlayColors() {
        let cases: [(InstantPageThemeType, UInt32, UInt32, UInt32, UInt32)] = [
            (.light, 0x007ee5, 0x007ee5, 0xffffff, 0xffffff), (.sepia, 0xd19600, 0xd19601, 0xf8f1e2, 0xf8f1e2),
            (.gray, 0x5ac8fa, 0x54b9f8, 0x5a5a5c, 0x5a5a5c), (.dark, 0x5ac8fa, 0x50b6f3, 0x000000, 0x232323)
        ]
        for (type, link, accent, background, overlay) in cases {
            let theme = instantPageThemeForType(type, settings: .defaultSettings)
            XCTAssertEqual([theme.linkColor, theme.panelAccentColor, theme.pageBackgroundColor, theme.overlayPanelColor],
                           [link, accent, background, overlay].map { NSColor(rgb: $0) })
            XCTAssertEqual(theme.separatorColor, theme.panelSecondaryColor)
            XCTAssertEqual(theme.quoteAccentColor, theme.textCategories.paragraph.color)
        }
    }
    func testMarkdownPrefixKeepsRemainingFormattingAndAttachmentAtoms() {
        let linked: RichText = .url(text: .bold(.plain("one")), url: "https://example.com", webpageId: nil)
        let text: RichText = .url(text: .bold(.plain("[ ] one")), url: "https://example.com", webpageId: nil)
        XCTAssertEqual(markdownDroppingPrefixLength(4, from: text), linked)
        XCTAssertEqual(markdownDroppingPrefixLength(7, from: text), .empty)
        XCTAssertEqual(markdownDroppingPrefixLength(2, from: .formula(latex: "xy+1")), .plain("+1"))
        let emoji: RichText = .textCustomEmoji(fileId: 1, alt: "")
        XCTAssertEqual(markdownDroppingPrefixLength(1, from: emoji), emoji)
        XCTAssertFalse(markdownHasDisplayableContent(emoji))
        XCTAssertFalse(markdownIsWhitespaceOnly(emoji))
        XCTAssertTrue(markdownHasDisplayableContent(.bold(.plain(" "))))
        XCTAssertTrue(markdownIsWhitespaceOnly(.bold(.plain(" "))))
    }

    func testRawMediaAndCreditsHaveDifferentSpacing() {
        let plain = InstantPageCaption(text: .empty, credit: .empty)
        let credit = InstantPageCaption(text: .empty, credit: .plain("Credit"))
        let raw = InstantPageBlock.slideshow(items: [], caption: plain)
        let credited = InstantPageBlock.slideshow(items: [], caption: credit)
        let map = InstantPageBlock.map(latitude: 0, longitude: 0, zoom: 1, dimensions: PixelDimensions(width: 10, height: 10), caption: credit)
        XCTAssertEqual(instantPageV2Spacing(upper: raw, lower: raw), 1)
        XCTAssertEqual(instantPageV2Spacing(upper: raw, lower: .paragraph(.empty)), 9)
        XCTAssertEqual(instantPageV2Spacing(upper: credited, lower: .paragraph(.empty)), 18)
        XCTAssertEqual(instantPageV2Spacing(upper: credited, lower: nil), 6)
        XCTAssertEqual(instantPageV2Spacing(upper: map, lower: nil), 4)
        XCTAssertEqual(instantPageV2Spacing(upper: nil, lower: .thinking(.empty)), 6)
        XCTAssertEqual(instantPageV2Spacing(upper: credited, lower: .unsupported), 4)
        XCTAssertEqual(spacingBetweenBlocks(upper: raw, lower: nil, fitToWidth: true), 0)
        XCTAssertEqual(spacingBetweenBlocks(upper: raw, lower: nil, fitToWidth: false), 25)
    }

    func testReaderThemeCategoriesKeepSizesAndSerifPreference() {
        for type: InstantPageThemeType in [.light, .sepia, .gray, .dark] {
            let theme = instantPageThemeForType(type, settings: InstantViewAppearance(fontSerif: true, state: [:]))
            let categories: [InstantPageTextCategoryType] = [.kicker, .header, .subheader, .paragraph, .caption, .credit, .table, .article]
            let text = categories.map { theme.textCategories.attributes(type: $0, link: true) }
            XCTAssertEqual(text.map { $0.font.size }, [15, 24, 19, 17, 15, 13, 15, 18])
            XCTAssertEqual(text.map { $0.font.lineSpacingFactor }, [0.685, 0.685, 0.685, 1, 1, 1, 1, 1])
            XCTAssertTrue(text.allSatisfy { ($0.font.style == .serif) && $0.underline })
            XCTAssertEqual(text[0].color, text[3].color)
            XCTAssertEqual(text[4].color, text[5].color)
        }
    }

    func testInlineFileImageHeightIsAvailableToTableLayout() {
        let id = MediaId(namespace: Namespaces.Media.CloudFile, id: 1)
        let file = TelegramMediaFile(fileId: id, partialReference: nil, resource: LocalFileMediaResource(fileId: 1),
                                     previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil,
                                     mimeType: "image/png", size: 25, attributes: [], alternativeRepresentations: [])
        let webpage = TelegramMediaWebpage(webpageId: id, content: .Pending(0, nil))
        let text = instantPageText(.image(id: id, dimensions: PixelDimensions(width: 40, height: 90)), styleStack: InstantPageTextStyleStack())
        let (_, imageHeights, _) = layoutTextItemWithString(text, boundingWidth: 200, offset: .zero, media: [id: file], webpage: webpage)
        XCTAssertEqual(imageHeights, [90])
    }
}
