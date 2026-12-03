import AppKit
import ChatHistoryModel
import ChatModeTypes
import Postbox
import TelegramCore
import TelegramTheme
import TGUIKit
import XCTest
@testable import ChatUI

extension ChatHistoryMediaModeTests {
    func testAnInvoiceWithoutAPictureKeepsReleasesGapBelowAnAuthorNameAndNoneWithoutOne() throws {
        try cardContext { _, peer, interaction in
            let invoice = TelegramMediaInvoice(title: "Sneakers", description: "Limited", photo: nil, receiptMessageId: nil, currency: "XTR", totalAmount: 1999,
                                               startParam: "lab", extendedMedia: nil, subscriptionPeriod: nil, flags: [], version: TelegramMediaInvoice.lastVersion)
            let message = cardMessage(chat: peer, media: [invoice])
            let source = try XCTUnwrap(ChatCompactInvoiceCard.source(message, interaction: interaction, presentation: theme, isIncoming: true))
            let card = try XCTUnwrap(ChatCompactInvoiceCard.make(source, blockWidth: 320, corners: ChatCompactInvoiceCard.corners(isIncoming: true, neighbors: .extracted, hasHeader: true)))
            XCTAssertNil(card.arguments)
            let right = ChatCompactRowGeometry.Right(date: CGSize(width: 44, height: 14))
            let inner = ChatHistoryMetrics.defaultContentInnerInset
            let named = try XCTUnwrap(ChatCompactCardGeometry.invoice(card, rowWidth: 460, isIncoming: true, chrome: .init(avatarInset: 36, headerHeight: 17, nameWidth: 80), right: right))
            XCTAssertEqual(named.contentFrame.minY, card.topOffset + 17 + inner + 2, accuracy: 0.5)
            let anonymous = try XCTUnwrap(ChatCompactCardGeometry.invoice(card, rowWidth: 460, isIncoming: true, chrome: .none, right: right))
            XCTAssertEqual(anonymous.contentFrame.minY, card.topOffset + 2 - ChatCompactInvoiceCard.mediaBubbleCornerInset * 2 + 0, accuracy: 0.5)
            XCTAssertGreaterThan(named.height, anonymous.height)
        }
    }
}
