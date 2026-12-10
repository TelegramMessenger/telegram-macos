import XCTest
import ChatHistoryModel
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func restoreRequestPage() -> InstantPage {
        InstantPage(blocks: [
            .paragraph(.concat([.plain("🆘 "), .bold(.plain("Restore request #2459"))])),
            .paragraph(.plain("Submitted 06.12.26 20:10:56 UTC")),
            .paragraph(.concat([.plain("Victim "), .textHashtag(text: .plain("#tq8479455915")), .plain("\n"), .textMention(text: .plain("@AngelSkyeDollla")), .plain(" [Skye]")])),
            .paragraph(.concat([.url(text: .plain("panel"), url: "https://example.com/panel", webpageId: nil), .plain("  "),
                                .url(text: .plain("blacklist"), url: "https://example.com/blacklist", webpageId: nil)])),
            .subheader(.plain("Submitted answers")),
            .paragraph(.concat([.bold(.plain("Account access: ")), .plain("No")])),
            .paragraph(.concat([.bold(.plain("Login issue: ")), .plain("I see \"Too many attempts\", told to wait")]))
        ], media: [:], isComplete: true, rtl: false, url: "", views: nil)
    }

    private func restoreRequest(id: Int32, peer: Peer, text: String) -> Message {
        let page = restoreRequestPage()
        var attributes: [MessageAttribute] = [RichTextMessageAttribute(instantPage: page, fullInstantPage: nil)]
        let hashtag = (text as NSString).range(of: "#tq8479455915")
        if hashtag.location != NSNotFound {
            attributes.append(TextEntitiesMessageAttribute(entities: [MessageTextEntity(range: hashtag.location ..< NSMaxRange(hashtag), type: .Hashtag)]))
            attributes.append(EditedMessageAttribute(date: 1_800_000_100, isHidden: false))
        }
        return cardMessage(id: id, chat: peer, media: []).withUpdatedAuthor(peer).withUpdatedFlags([.Incoming])
            .withUpdatedText(text).withUpdatedAttributes(attributes)
    }

    func testRichMessageWithTextAddedByAnEditDrawsThePageAndTheTextInOneBubble() throws {
        try cardContext { _, peer, interaction in
            let width: CGFloat = 460
            let appended = "\n\nRecent sessions of user #tq8479455915 were logged out (by aBogatov 23:13, 6 Dec 2026)."
            let pageOnly = try XCTUnwrap(prepareRows([cardEntry(restoreRequest(id: 301, peer: peer, text: ""))], interaction: interaction, width: width).first as? ChatCompactTextItem)
            let edited = try XCTUnwrap(prepareRows([cardEntry(restoreRequest(id: 302, peer: peer, text: appended))], interaction: interaction, width: width).first as? ChatCompactTextItem)
            XCTAssertNil(pageOnly.richTrailingTextTop)

            let pageBubble = try XCTUnwrap(ChatLoomTextBubble.make(pageOnly, width: width, textOffset: 0))
            let editedBubble = try XCTUnwrap(ChatLoomTextBubble.make(edited, width: width, textOffset: 0))
            let pageAnchor = try XCTUnwrap(pageBubble.extras.anchors.first { $0.id == "richtext" }).frame
            let editedAnchor = try XCTUnwrap(editedBubble.extras.anchors.first { $0.id == "richtext" }).frame
            XCTAssertEqual(editedAnchor, pageAnchor)

            let pageTexts = pageBubble.extras.texts.compactMap { $0.richText?.string.string }
            let editedTexts = editedBubble.extras.texts.compactMap { $0.richText?.string.string }
            XCTAssertEqual(editedTexts, pageTexts)
            XCTAssertTrue(editedTexts.contains { $0.contains("Restore request #2459") })
            XCTAssertTrue(editedTexts.contains { $0.contains("Login issue") })

            let top = try XCTUnwrap(edited.richTrailingTextTop)
            let trailing = try XCTUnwrap(editedBubble.extras.parts.first { $0.suffix == "tx" }).text
            XCTAssertEqual((trailing.layout as? ChatHostSelectableText)?.attributedString.string, appended)
            XCTAssertEqual(trailing.origin.y, editedAnchor.minY + top, accuracy: 0.001)
            XCTAssertGreaterThanOrEqual(trailing.origin.y, editedAnchor.maxY)
            XCTAssertTrue(editedBubble.backdrop.frame.contains(CGRect(origin: trailing.origin, size: trailing.drawingSize)))
            XCTAssertTrue(editedBubble.extras.texts.contains { $0.role == .body && $0.selectable && $0.frame.origin == trailing.origin })
            XCTAssertEqual(edited.height - pageOnly.height, editedBubble.backdrop.frame.height - pageBubble.backdrop.frame.height, accuracy: 0.5)
        }
    }
}
