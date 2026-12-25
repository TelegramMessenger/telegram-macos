import Foundation
import MessageTypes
import Postbox
import TelegramCore
import XCTest
@testable import InstantPageRendering

final class InstantPageRichTextMeaningTests: XCTestCase {
    private func targets(_ text: RichText) -> [String?] {
        instantPageText(text, styleStack: InstantPageTextStyleStack()).spans.map { $0.url?.url }
    }

    func testEveryLinkOfTheRuleIsALinkWithTheSameTargetInTheArticle() {
        let plain = RichText.plain("a b")
        let texts: [RichText] = [
            .url(text: plain, url: "https://example.com", webpageId: nil), .email(text: plain, email: "me@example.com"), .phone(text: plain, phone: "+100"),
            .textAutoEmail(text: plain), .textAutoPhone(text: plain), .textAutoUrl(text: plain), .textMention(text: plain), .textHashtag(text: plain),
            .textBotCommand(text: plain), .textCashtag(text: plain), .textTonAddress(text: plain), .textMentionName(text: plain, peerId: 5),
        ]
        for text in texts {
            guard case let .linked(link, _) = RichTextMeaning.of(text) else { return XCTFail("\(text)") }
            XCTAssertEqual(targets(text), [link.target], "\(text)")
        }
    }

    func testAMarkAndACardNumberHaveNoTarget() {
        XCTAssertEqual(targets(.textBankCard(text: .plain("4242"))), [nil])
        XCTAssertEqual(targets(.textDate(text: .plain("noon"), date: 1, format: nil)), [nil])
        XCTAssertEqual(targets(.marked(.plain("m"))), [nil])
    }

    func testAMentionNameWithoutARealUserIdKeepsTheLinkAroundIt() {
        for id: Int64 in [0, -3, 1 << 52] {
            let text = RichText.url(text: .textMentionName(text: .plain("Ann"), peerId: id), url: "https://example.com", webpageId: nil)
            XCTAssertEqual(targets(text), ["https://example.com"], "\(id)")
        }
    }

    func testAnEmptyAnchorStillTakesAPlaceInTheText() {
        let text = instantPageText(.anchor(text: .empty, name: "here"), styleStack: InstantPageTextStyleStack())
        XCTAssertEqual(text.string, "\u{200b}")
    }

    func testDeepNestingLaysOutWithoutStopping() {
        var text = RichText.plain("deep")
        for index in 0 ..< 300 { text = index.isMultiple(of: 2) ? .marked(text) : .textAutoUrl(text: text) }
        XCTAssertEqual(instantPageText(text, styleStack: InstantPageTextStyleStack()).string, "deep")
    }
}
