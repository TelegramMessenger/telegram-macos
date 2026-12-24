import LoomCore; import LoomUI; import Colors
import Foundation
import XCTest
import Postbox
import TelegramCore
#if canImport(ChatModeTypes)
import ChatModeTypes
#endif
@testable import InstantPageRendering

final class InstantPageRichQuoteTests: XCTestCase {
    func testLinkWrappersPreserveRoutingAndLeaveTheFollowingRunUnstyled() {
        let cases: [(RichText, String, Bool)] = [
            (.email(text: .plain("mail"), email: "name@example.com"), "mailto:name@example.com", true),
            (.phone(text: .plain("phone"), phone: "+123"), "tel:+123", true),
            (.textAutoUrl(text: .plain("https://example.com")), "https://example.com", false),
            (.textAutoEmail(text: .plain("name@example.com")), "mailto:name@example.com", false),
            (.textAutoPhone(text: .plain("+123")), "tel:+123", false),
            (.textMention(text: .plain("@name")), "@name", false),
            (.textMentionName(text: .plain("name"), peerId: 123), "tg://user?id=123", false),
            (.textHashtag(text: .plain("#tag")), "#tag", false),
            (.textBotCommand(text: .plain("/start")), "/start", false),
            (.textCashtag(text: .plain("$USD")), "$USD", false)
        ]
        for (text, url, underlined) in cases {
            let style = InstantPageTextStyleStack()
            style.push(.linkColor(PlatformColor(0xff0000)))
            let rendered = instantPageText(.concat([text, .plain(".")]), styleStack: style)
            XCTAssertEqual(rendered.spans.first?.url, InstantPageUrlItem(url: url, webpageId: nil))
            XCTAssertEqual(rendered.spans.first?.face.underline, underlined)
            XCTAssertNil(rendered.spans.last?.url)
            #if canImport(CoreText)
            XCTAssertEqual(rendered.spans.last?.color?.convertedToSRGB, .black)
            #else
            XCTAssertEqual(rendered.spans.last?.color, .black)
            #endif
        }
    }

    func testAdjacentMarkedRunsKeepDistinctGeometry() throws {
        let style = InstantPageTextStyleStack()
        style.push(.markerColor(PlatformColor(0xffff00)))
        let text: RichText = .marked(.concat([.plain("one"), .plain("two")]))
        let rendered = instantPageText(text, styleStack: style)
        let item = try XCTUnwrap(layoutTextItemWithString(rendered, boundingWidth: 200, offset: .zero, media: [:], webpage: nil).0)
        let marks = try XCTUnwrap(item.lines.first).markedItems
        XCTAssertEqual(marks.count, 2)
        XCTAssertEqual(marks.map(\.color), [PlatformColor(0xffff00), PlatformColor(0xffff00)])
        XCTAssertLessThan(marks[0].frame.minX, marks[1].frame.minX)
    }

    func testTextAttachmentsKeepTheirRangesAndGeometryInBothLineBoxes() throws {
        let id = MediaId(namespace: Namespaces.Media.CloudFile, id: 7)
        let button = InstantPageButton(text: .plain("Open"), action: .url("https://example.com"), color: nil)
        let style = InstantPageTextStyleStack()
        let text: RichText = .concat([.image(id: id, dimensions: PixelDimensions(width: 40, height: 28)), .plain("x"),
                                     .textButton(button), .textCustomEmoji(fileId: 11, alt: "🦆"), .anchor(text: .empty, name: "end")])
        let attributed = instantPageText(text, styleStack: style)
        XCTAssertEqual(attributed.string, " x  \u{200b}")
        for trueLineBox in [false, true] {
            let item = try XCTUnwrap(layoutTextItemWithString(attributed, boundingWidth: 250, offset: .zero,
                                                            computeRevealCharacterRects: true, trueLineBox: trueLineBox).0)
            let line = try XCTUnwrap(item.lines.first)
            XCTAssertEqual(line.imageItems.map(\.id), [id])
            XCTAssertEqual(line.imageItems.map(\.frame.size), [CGSize(width: 40, height: 28)])
            XCTAssertEqual(line.buttonItems.map(\.attachment.button), [button])
            XCTAssertEqual(line.buttonItems.map(\.range.location), [2])
            XCTAssertEqual(line.emojiItems.map(\.range.location), [3])
            XCTAssertEqual(line.characterRects?.count, 5)
            XCTAssertEqual(item.anchors["end"]?.0, 0)
            XCTAssertEqual(item.anchors["end"]?.1, true)
        }
    }

    func testStyleStackKeepsInnerFontAndLinkColorAndSuppressesUnderlinedSubscript() {
        let style = InstantPageTextStyleStack()
        for value: InstantPageTextStyle<PlatformColor> in [.fontSize(50), .fontSize(20), .fontFixed(true), .bold, .italic,
                                              .textColor(.black), .linkColor(PlatformColor(0x0000ff)), .linkColor(PlatformColor(0xff0000)), .link(true),
                                              .linkMarkerColor(PlatformColor(0xffff00)), .markerColor(PlatformColor(0x00ff00)), .marker, .subscript, .underline] {
            style.push(value)
        }
        let span = style.span("A")
        #if canImport(CoreText)
        XCTAssertEqual(span.font, LoomFont.named("Menlo-BoldItalic", size: 17))
        #else
        XCTAssertEqual(span.font, LoomFontFamily.monospaced.font(17, weight: .bold, italic: true))
        #endif
        XCTAssertEqual(span.face.baseline, 7)
        XCTAssertFalse(span.face.underline)
        XCTAssertEqual(span.color, PlatformColor(0xff0000))
        XCTAssertEqual(span.marker, PlatformColor(0x00ff00))
    }

    #if canImport(ChatModeTypes)
    func testRichQuotePreviewUsesUTF16EntityRangesAcrossParts() {
        let quote = EngineMessageReplyQuote(text: "", offset: nil, entities: [], media: nil, richText: [
            .bold(.plain("😀")),
            .concat([.formula(latex: "x^2"), .textCustomEmoji(fileId: 123, alt: "👍")])
        ])
        let preview = messageReplyQuoteText(quote)
        XCTAssertEqual(preview.text, "😀\n𝑓𝑥👍")
        XCTAssertEqual(preview.entities, [
            MessageTextEntity(range: 0 ..< 2, type: .Bold),
            MessageTextEntity(range: 7 ..< 9, type: .CustomEmoji(stickerPack: nil, fileId: 123))
        ])
    }

    func testLegacyQuotePreviewPreservesEntities() {
        let entities = [MessageTextEntity(range: 0 ..< 4, type: .Italic)]
        let quote = EngineMessageReplyQuote(text: "text", offset: 3, entities: entities, media: nil)
        let preview = messageReplyQuoteText(quote)
        XCTAssertEqual(preview.text, quote.text)
        XCTAssertEqual(preview.entities, entities)
    }
    #endif
}
