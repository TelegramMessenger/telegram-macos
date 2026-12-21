import XCTest
import TelegramCore
@testable import InstantPageRendering

final class ChatSuspiciousSenderPageTests: XCTestCase {
    private func shown(_ blocks: [InstantPageBlock]) -> [InstantPageBlock] {
        instantPageForSuspiciousSender(InstantPage(blocks: blocks, media: [:], isComplete: true, rtl: false, url: "", views: nil)).blocks
    }

    private func shownText(_ text: RichText) -> RichText {
        guard case let .paragraph(result) = shown([.paragraph(text)]).first else { XCTFail(); return .empty }
        return result
    }

    private func button(_ label: String, isLink: Bool) -> InstantPageButton {
        InstantPageButton(text: .plain(label), action: .url("https://example.com"), color: nil, isLink: isLink)
    }

    func testSuspiciousSenderStripsLinksButtonsAndNestedMediaUrls() {
        let inner = RichText.bold(.plain("x"))
        let stripped: [RichText] = [
            .url(text: inner, url: "https://example.com", webpageId: nil), .email(text: inner, email: "a@b.c"),
            .textAutoEmail(text: inner), .textAutoUrl(text: inner), .textBankCard(text: inner), .textTonAddress(text: inner),
            .textCashtag(text: inner), .textHashtag(text: inner), .textMention(text: inner), .textMentionName(text: inner, peerId: 1)
        ]
        for text in stripped { XCTAssertEqual(shownText(.concat([.plain("a "), text])), .concat([.plain("a "), inner])) }

        let kept: [RichText] = [
            .phone(text: .plain("+1"), phone: "+1"), .textAutoPhone(text: .plain("+1")), .textBotCommand(text: .plain("/start")),
            .textDate(text: .plain("today"), date: 1, format: nil), .anchor(text: .plain("a"), name: "a"),
            .textCustomEmoji(fileId: 1, alt: "a"), .textSpoiler(text: .plain("s"))
        ]
        for text in kept { XCTAssertEqual(shownText(text), text) }

        let link = RichText.url(text: .plain("x"), url: "https://example.com", webpageId: nil), plain = RichText.plain("x")
        XCTAssertEqual(shownText(.textSpoiler(text: link)), .textSpoiler(text: plain))
        XCTAssertEqual(shownText(.italic(.underline(link))), .italic(.underline(plain)))
        XCTAssertEqual(shownText(.concat([.plain("a"), .textButton(button("Pay", isLink: false))])), .concat([.plain("a"), .empty]))
        XCTAssertEqual(shownText(.concat([.plain("a"), .textButton(button("here", isLink: true))])), .concat([.plain("a"), .plain("here")]))

        let rowBlocks: [InstantPageBlock] = [.paragraph(.plain("one")), .buttonRow(alignment: .center, buttons: [button("Open", isLink: false)]), .paragraph(.url(text: .plain("two"), url: "https://example.com", webpageId: nil))]
        let rowResult = shown(rowBlocks)
        XCTAssertTrue(rowResult.count == 3 && rowResult[1] == .buttonRow(alignment: .center, buttons: []))
        let origNodes = instantPageQuotableNodes(rowBlocks), shownNodes = instantPageQuotableNodes(rowResult)
        XCTAssertTrue(shownNodes.map(\.id) == origNodes.map(\.id) && shownNodes.map(\.flatText) == origNodes.map(\.flatText))

        let cap = InstantPageCaption(text: link, credit: link), plainCap = InstantPageCaption(text: plain, credit: plain)
        func nested(_ t: RichText, _ c: InstantPageCaption, _ url: String?) -> [InstantPageBlock] {
            [
                .list(items: [.text(t, nil, nil), .blocks([.paragraph(t)], nil, nil)], ordered: false),
                .table(title: t, rows: [.init(cells: [.init(text: t, header: false, alignment: .left, verticalAlignment: .top, colspan: 1, rowspan: 1)])], bordered: false, striped: false, compact: false),
                .details(title: t, blocks: [.paragraph(t)], expanded: false),
                .blockQuote(blocks: [.paragraph(t)], caption: t, collapsed: nil),
                .image(id: EngineMedia.Id(namespace: 0, id: 1), caption: c, url: url, webpageId: nil, spoiler: false)
            ]
        }
        XCTAssertEqual(shown(nested(link, cap, "https://example.com")), nested(plain, plainCap, nil))

        let clean: [InstantPageBlock] = [.heading(text: .bold(.plain("h")), level: 1), .paragraph(.plain("p")), .formula(latex: "x")]
        XCTAssertEqual(shown(clean), clean)
    }
}
