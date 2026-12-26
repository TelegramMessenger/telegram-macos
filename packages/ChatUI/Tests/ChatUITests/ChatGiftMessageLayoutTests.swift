import XCTest
import Foundation
import ChatHistoryModel
import ChatModeTypes
import Postbox
import TelegramCore
import LoomCore; import PlatformServices; import LoomSignalBridge; import Colors
import LoomUI
import TelegramTheme
import LocalAnimations
@testable import ChatUI

final class ChatGiftMessageLayoutTests: XCTestCase {
    private let peerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))

    override func setUp() {
        super.setUp()
        UITestBootstrap.install()
    }

    private func spans(_ text: String) -> ChatTextSpans {
        ChatTextSpans(text, color: theme.colors.text, font: .normal(.text))
    }

    private func label(_ text: String) -> LoomCoreTextBackend.Label {
        LoomCoreTextBackend.Label(text, font: .normal(.text), color: theme.colors.text.cgColor)
    }

    private func source(unique: Bool, refunded: Bool = false) -> ChatServicePayloads.GiftData.Source {
        let gift: StarGift
        if unique {
            gift = .unique(.init(id: 1, giftId: 1, title: "Desk Calendar", number: 96344, slug: "DeskCalendar-96344", owner: .peerId(peerId), attributes: [], availability: .init(issued: 1, total: 100), giftAddress: nil, resellAmounts: nil, resellForTonOnly: false, releasedBy: nil, valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil, flags: [], themePeerId: nil, peerColor: nil, hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil))
        } else {
            gift = .generic(.init(id: 1, title: nil, file: LocalAnimatedSticker.gift.file, price: 50, convertStars: 43, availability: nil, soldOut: nil, flags: [], upgradeStars: nil, releasedBy: nil, perUserLimit: nil, lockedUntilDate: nil, auctionSlug: nil, auctionGiftsPerRound: nil, auctionStartDate: nil, upgradeVariantsCount: nil, background: nil))
        }
        let details = Star_TransactionPurpose.GiftDetails(gift: gift, savedToProfile: false, upgraded: unique, reference: nil, isRefunded: refunded)
        return .starGift(amount: 0, date: 1, from: nil, to: nil, details: details)
    }

    private func data(source: ChatServicePayloads.GiftData.Source, text: String = "Gift from Sender", info: ChatTextSpans? = nil, attributes: ChatServicePayloads.GiftData.UniqueAttributes? = nil, message: ChatServicePayloads.GiftData.GiftMessage? = nil, author: LoomCoreTextBackend.Label? = nil) -> ChatServicePayloads.GiftData {
        return .init(from: peerId, to: peerId, text: label(text), info: info, source: source, ribbon: nil, uniqueAttributes: attributes, giftMessage: message, authorTitle: author, author: nil, isPrepaidUpgrade: false)
    }

    func testCollectibleAndOrdinaryGiftArtworkUsesRequestedSize() {
        for unique in [false, true] {
            let gift = data(source: source(unique: unique))
            XCTAssertEqual(gift.stickerSize, CGSize(width: 120, height: 120))
            XCTAssertEqual(gift.height, 140 + gift.text.layoutSize.height + 15 + 38)
        }
    }

    func testPremiumStarsAndTonKeepTheirOriginalGeometry() {
        let sources: [ChatServicePayloads.GiftData.Source] = [
            .premium(days: 90),
            .stars(amount: 100, date: 1, transactionId: nil, peer: nil),
            .ton(amount: 100, date: 1, transactionId: nil, peer: nil)
        ]
        for source in sources {
            let gift = data(source: source)
            XCTAssertEqual(gift.stickerSize, CGSize(width: 150, height: 150))
            XCTAssertEqual(gift.height, 170 + gift.text.layoutSize.height + 15 + 38)
        }
    }

    func testCollectibleAttributesAndLongSenderRetainTheirSpace() {
        let attributes = ChatServicePayloads.GiftData.UniqueAttributes(header: label("Desk Calendar #96344"), attributes: [
            .init(name: label("Model"), value: label("Cat Seasons")),
            .init(name: label("Symbol"), value: label("Mannaz Rune")),
            .init(name: label("Backdrop"), value: label("Cappuccino"))
        ])
        let gift = data(source: source(unique: true), text: "Gift from a sender with a very long display name", attributes: attributes)
        XCTAssertGreaterThan(gift.text.lineCount, 1)
        XCTAssertEqual(gift.height, 140 + gift.text.layoutSize.height + 15 + attributes.height + 38)
        XCTAssertEqual(gift.stickerSize.width, gift.stickerSize.height)
    }

    func testRefundedGiftWithoutAttributesStillUsesCompactArtwork() throws {
        for unique in [false, true] {
            let gift = data(source: source(unique: unique, refunded: true), info: spans("This gift was refunded."))
            let info = try XCTUnwrap(gift.info)
            XCTAssertNil(gift.uniqueAttributes)
            XCTAssertEqual(gift.stickerSize, CGSize(width: 120, height: 120))
            XCTAssertEqual(gift.height, 140 + gift.text.layoutSize.height + 15 + 4 + info.layoutSize.height + 38)
        }
    }

    func testGiftMessageAndAuthorRetainTheirSpace() throws {
        let message = ChatServicePayloads.GiftData.GiftMessage(peer: nil, text: spans("A longer gift message that wraps onto several lines in the card."))
        let gift = data(source: source(unique: true), message: message, author: label("Sender"))
        let author = try XCTUnwrap(gift.authorBlock)
        XCTAssertGreaterThan(message.text.lineCount, 1)
        XCTAssertEqual(gift.height, 140 + gift.text.layoutSize.height + 15 + message.height + author.size.height + 38)
    }
}
