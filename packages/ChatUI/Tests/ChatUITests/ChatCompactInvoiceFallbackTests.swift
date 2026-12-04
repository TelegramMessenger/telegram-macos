import AppKit
import ChatHistoryModel
import ChatModeTypes
import Postbox
import TelegramCore
import TelegramTheme
import TelegramUtils
import TGUIKit
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    private func invoice(description: String, photoAttributes: [TelegramMediaFileAttribute]? = nil) -> TelegramMediaInvoice {
        let photo = photoAttributes.map { TelegramMediaWebFile(resource: LocalFileMediaResource(fileId: 41), mimeType: "image/jpeg", size: 0, attributes: $0) }
        return TelegramMediaInvoice(title: "Lab sneakers", description: description, photo: photo, receiptMessageId: nil, currency: "XTR", totalAmount: 1999,
                                    startParam: "lab", extendedMedia: nil, subscriptionPeriod: nil, flags: [], version: TelegramMediaInvoice.lastVersion)
    }

    private final class DetectedLink: NSObject {}

    func testInvoiceDescriptionWithADetectedLinkLaysOutWithItsLinkKeptAndNoUnderline() throws {
        try cardContext { _, peer, interaction in
            let description = "Details at https://example.com/shoes today"
            let message = cardMessage(chat: peer, media: [invoice(description: description)])
            let base = try XCTUnwrap(ChatCompactInvoiceCard.source(message, interaction: interaction, presentation: theme, isIncoming: false))
            let attributed = NSMutableAttributedString(attributedString: base.string)
            let range = (attributed.string as NSString).range(of: "https://example.com/shoes")
            attributed.addAttribute(.link, value: DetectedLink(), range: range)
            attributed.addAttribute(.cursor, value: NSCursor.pointingHand, range: range)
            let decorations = ChatCompactTextLayout.Decorations(strokeLinks: false, isDomainLink: { _, _ in false },
                                                                vouchedKeys: ChatLoomTextBubble.AttributeKeys.vouched([.links, .entities]), highlight: nil)
            XCTAssertNil(ChatCompactTextLayout.body(attributed, maxWidth: 300, decorations: decorations), "the cursor attribute is what detected links carry")
            let plain = ChatCompactTextLayout.plainValues(attributed, keeping: decorations.vouchedKeys)
            XCTAssertNotNil(plain.attribute(.link, at: range.location, effectiveRange: nil))
            XCTAssertNil(plain.attribute(.cursor, at: range.location, effectiveRange: nil))
            let source = ChatCompactInvoiceCard.Source(message: message, media: base.media, string: plain, decorations: decorations, interactions: TextViewInteractions(),
                                                       paymentText: nil, photoSize: nil)
            let card = try XCTUnwrap(ChatCompactInvoiceCard.make(source, blockWidth: 320, corners: ChatCompactInvoiceCard.corners(isIncoming: false, neighbors: .extracted, hasHeader: false)))
            XCTAssertGreaterThan(card.contentSize.height, 0)
            XCTAssertNotNil(ChatCompactInvoiceCard.makeList(source, blockWidth: 320))
            XCTAssertTrue(card.text.host.fills.isEmpty)
            XCTAssertTrue(card.text.host.backgroundFills.isEmpty)
        }
    }

    func testInvoiceWithAPhotoWithoutASizeOrWithoutADescriptionStillBuildsATextCard() throws {
        try cardContext { _, peer, interaction in
            let noSize = cardMessage(chat: peer, media: [invoice(description: "A pair of sneakers", photoAttributes: [])])
            XCTAssertTrue(ChatCompactInvoiceCard.handles(noSize))
            let source = try XCTUnwrap(ChatCompactInvoiceCard.source(noSize, interaction: interaction, presentation: theme, isIncoming: false))
            XCTAssertNil(source.photoSize)
            let card = try XCTUnwrap(ChatCompactInvoiceCard.make(source, blockWidth: 320, corners: ChatCompactInvoiceCard.corners(isIncoming: false, neighbors: .extracted, hasHeader: false)))
            XCTAssertNil(card.arguments)
            let empty = cardMessage(id: 2, chat: peer, media: [invoice(description: "")])
            XCTAssertTrue(ChatCompactInvoiceCard.handles(empty))
            let emptySource = try XCTUnwrap(ChatCompactInvoiceCard.source(empty, interaction: interaction, presentation: theme, isIncoming: false))
            XCTAssertFalse(emptySource.string.string.hasSuffix("\n"))
            XCTAssertNotNil(ChatCompactInvoiceCard.make(emptySource, blockWidth: 320, corners: ChatCompactInvoiceCard.corners(isIncoming: false, neighbors: .extracted, hasHeader: false)))
        }
    }

    func testInvoiceThatIsAReplyBuildsACardRowWithTheReplyHeader() throws {
        try cardContext { _, peer, interaction in
            let original = cardMessage(id: 5, chat: peer, media: [])
            for photo in [nil, [TelegramMediaFileAttribute.ImageSize(size: PixelDimensions(width: 640, height: 400))]] as [[TelegramMediaFileAttribute]?] {
                let message = cardMessage(id: 6, chat: peer, media: [invoice(description: "A pair of sneakers", photoAttributes: photo)], replyTo: original)
                let item = try XCTUnwrap(ChatCompactCardItem.make(CGSize(width: 460, height: 0), entry: cardEntry(message), interaction: interaction, presentation: theme))
                _ = item.makeSize(460, oldWidth: 0)
                XCTAssertNotNil(item.compactReply)
                let geometry = try XCTUnwrap(item.geometry)
                XCTAssertTrue(geometry.drawable)
                XCTAssertGreaterThan(geometry.height, 0)
            }
        }
    }

    func testInvoiceSourceKeepsDetectedLinksWithoutUnderliningThem() throws {
        try cardContext { _, peer, interaction in
            installLinkDetectingHooks()
            let message = cardMessage(chat: peer, media: [invoice(description: "Details at https://example.com/shoes today")])
            let source = try XCTUnwrap(ChatCompactInvoiceCard.source(message, interaction: interaction, presentation: theme, isIncoming: false))
            var links = 0
            source.string.enumerateAttribute(.link, in: NSRange(location: 0, length: source.string.length), options: []) { value, _, _ in
                if value != nil { links += 1 }
            }
            XCTAssertEqual(links, 1)
            let decorations = try XCTUnwrap(source.decorations)
            XCTAssertFalse(decorations.strokeLinks)
            XCTAssertNil(source.string.attribute(.cursor, at: (source.string.string as NSString).range(of: "https://example.com/shoes").location, effectiveRange: nil))
            let card = try XCTUnwrap(ChatCompactInvoiceCard.make(source, blockWidth: 320, corners: ChatCompactInvoiceCard.corners(isIncoming: false, neighbors: .extracted, hasHeader: false)))
            XCTAssertTrue(card.text.host.backgroundFills.isEmpty)
            XCTAssertNotNil(ChatCompactInvoiceCard.makeList(source, blockWidth: 320))
        }
    }
}
