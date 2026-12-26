import CurrencyFormat
import Foundation
import Localization
import XCTest
import Postbox
import TelegramCore
@testable import ChatModeTypes

final class OnchainGiftOfferTests: XCTestCase {
    override func setUp() {
        super.setUp()
        applyStrings([
            .string(key: "StarGift.OnchainOffer.AwaitingExpiryConfirmation", value: "Offer deadline passed. Waiting for on-chain confirmation."),
            .string(key: "StarGift.OnchainOffer.AwaitingGiftDelivery", value: "Payment settled. Waiting for gift delivery."),
            .string(key: "StarGift.OnchainOffer.BuyerRefund", value: "Buyer refund: %1$@"),
            .string(key: "StarGift.OnchainOffer.CancellationFee", value: "Cancellation fee: %1$@"),
            .string(key: "StarGift.OnchainOffer.CancellationProcessing", value: "Cancellation and refund are processing."),
            .string(key: "StarGift.OnchainOffer.GiftPurchased", value: "Offer accepted. You bought this gift."),
            .string(key: "StarGift.OnchainOffer.OfferAccepted", value: "You accepted the offer"),
            .string(key: "StarGift.OnchainOffer.OfferExpiresIn", value: "The offer expires in\n%1$@"),
            .string(key: "WalletUI.Integration.AwaitOnchainConfirmation", value: "Waiting for on-chain confirmation."),
            .string(key: "TonAmountFormat.Grams", value: "%1$@ Grams"),
        ])
    }

    override func tearDown() {
        applyStrings([])
        super.tearDown()
    }

    private let servicePeerId = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(777000))

    private struct OfferFixture: Encodable {
        let flags: StarGiftOnchainOffer.Flags
        let offerId: Int64 = 234
        let gift: StarGift
        let amount: Int64 = 4_123_456_789
        let feeBps: Int32 = 50
        let expiresAt: Int32
        let offerAddress = "escrow"
        let buyerRefund: Int64?
        let fine: Int64?
    }

    private func fixture(_ flags: StarGiftOnchainOffer.Flags, refund: Int64? = nil, fine: Int64? = nil, expiresAt: Int32 = 200) throws -> StarGiftOnchainOffer {
        let gift = StarGift.UniqueGift(id: 234, giftId: 1, title: "Desk Calendar", number: 234, slug: "DeskCalendar-234",
                                      owner: .address("owner"), attributes: [], availability: .init(issued: 1, total: 1000),
                                      giftAddress: "nft", resellAmounts: nil, resellForTonOnly: false, releasedBy: nil,
                                      valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil, flags: [],
                                      themePeerId: nil, peerColor: nil, hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil)
        let data = try JSONEncoder().encode(OfferFixture(flags: flags, gift: .unique(gift), expiresAt: expiresAt, buyerRefund: refund, fine: fine))
        return try JSONDecoder().decode(StarGiftOnchainOffer.self, from: data)
    }

    private func message(_ offer: StarGiftOnchainOffer, id: Int32, peerId: PeerId? = nil, incoming: Bool = true, replyTo: MessageId? = nil) -> Message {
        let service = TelegramUser(id: servicePeerId, accessHash: nil, firstName: "Telegram", lastName: nil, username: nil,
                                   phone: nil, photo: [], botInfo: nil, restrictionInfo: nil, flags: [], emojiStatus: nil,
                                   usernames: [], storiesHidden: nil, nameColor: nil, backgroundEmojiId: nil, profileColor: nil,
                                   profileBackgroundEmojiId: nil, subscriberCount: nil, verificationIconFileId: nil)
        let attributes: [MessageAttribute] = replyTo.map {
            [ReplyMessageAttribute(messageId: $0, threadMessageId: nil, quote: nil, isQuote: false, innerSubject: nil)]
        } ?? []
        return Message(stableId: 1, stableVersion: 0, id: .init(peerId: peerId ?? servicePeerId, namespace: Namespaces.Message.Cloud, id: id),
                       globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 100,
                       flags: incoming ? [.Incoming] : [], tags: [], globalTags: [], localTags: [], customTags: [],
                       forwardInfo: nil, author: service, text: "", attributes: attributes, media: [TelegramMediaAction(action: .starGiftOnchainOffer(offer))],
                       peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:],
                       associatedThreadInfo: nil, associatedStories: [:])
    }

    func testBuyerAndSellerUseTheirOwnServiceCardMessageIDs() throws {
        let seller = try XCTUnwrap(StarGiftOnchainOfferCard(message: message(fixture([]), id: 31)))
        let buyer = try XCTUnwrap(StarGiftOnchainOfferCard(message: message(fixture([.buyer]), id: 47)))
        XCTAssertEqual(seller.offer.offerId, buyer.offer.offerId)
        XCTAssertEqual(seller.messageId.id, 31)
        XCTAssertEqual(buyer.messageId.id, 47)
        XCTAssertTrue(seller.allows(.accept, at: 100))
        XCTAssertTrue(seller.allows(.decline, at: 100))
        XCTAssertFalse(seller.allows(.cancel, at: 100))
        XCTAssertFalse(buyer.allows(.accept, at: 100))
        XCTAssertFalse(buyer.allows(.decline, at: 100))
        XCTAssertTrue(buyer.allows(.cancel, at: 100))
        let otherChat = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
        XCTAssertNil(StarGiftOnchainOfferCard(message: message(buyer.offer, id: 47, peerId: otherChat)))
        XCTAssertNil(StarGiftOnchainOfferCard(message: message(buyer.offer, id: 47, incoming: false)))
        XCTAssertNil(StarGiftOnchainOfferCard(message: message(buyer.offer, id: 0)))
    }

    func testBackendStatesDisableActionsAndDeadlineDoesNotClaimRefund() throws {
        let flags: [StarGiftOnchainOffer.Flags] = [.accepted, .declined, .cancelled, .expired, .settled, .cancelling, .accepting]
        for flag in flags {
            for role: StarGiftOnchainOffer.Flags in [[], .buyer] {
                let card = try XCTUnwrap(StarGiftOnchainOfferCard(message: message(fixture(flag.union(role)), id: 47)))
                for action: StarGiftOnchainOfferDecision in [.accept, .decline, .cancel] {
                    XCTAssertFalse(card.allows(action, at: 100))
                }
            }
        }
        let timedOut = try fixture(.buyer)
        XCTAssertFalse(starGiftOnchainOfferAllows(.cancel, flags: timedOut.flags, expiresAt: 200, timestamp: 200))
        XCTAssertTrue(starGiftOnchainOfferDetails(timedOut, timestamp: 200).contains("Waiting for on-chain confirmation"))
        XCTAssertTrue(starGiftOnchainOfferDetails(try fixture(.settled), timestamp: 200).contains("Waiting for gift delivery"))
        XCTAssertEqual(starGiftOnchainOfferDetails(try fixture(.accepting), timestamp: 100), "Waiting for on-chain confirmation.")
        XCTAssertTrue(starGiftOnchainOfferDetails(try fixture([.settled, .accepting]), timestamp: 100).contains("Waiting for gift delivery"))
        XCTAssertEqual(starGiftOnchainOfferDetails(try fixture([.settled, .accepted]), timestamp: 200), "You accepted the offer")
        XCTAssertTrue(starGiftOnchainOfferDetails(try fixture([.settled, .accepted, .buyer]), timestamp: 200).contains("You bought"))
    }

    func testResolutionKeepsOriginalCardIdentityAndUsesTheSameTerminalDetails() throws {
        for role: StarGiftOnchainOffer.Flags in [[], .buyer] {
            let original = try XCTUnwrap(StarGiftOnchainOfferCard(message: message(fixture(role), id: 47)))
            XCTAssertTrue(original.allows(role.contains(.buyer) ? .cancel : .decline, at: 100))

            for status: StarGiftOnchainOffer.Flags in [.accepted, .declined, .expired, .cancelled] {
                let terminal = try fixture(role.union(status), refund: 3_623_456_788,
                                           fine: status == .cancelled ? 500_000_001 : nil)
                let edited = try XCTUnwrap(StarGiftOnchainOfferCard(message: message(terminal, id: 47)))
                let resolution = try XCTUnwrap(StarGiftOnchainOfferCard(message: message(terminal, id: 48, replyTo: original.messageId)))
                XCTAssertEqual(resolution.originalMessageId, original.messageId)
                XCTAssertNil(edited.originalMessageId)
                XCTAssertEqual(edited.messageId, original.messageId)
                XCTAssertNotEqual(resolution.messageId, original.messageId)
                XCTAssertEqual(resolution.offer.offerId, original.offer.offerId)
                XCTAssertEqual(starGiftOnchainOfferDetails(edited.offer, timestamp: 100),
                               starGiftOnchainOfferDetails(resolution.offer, timestamp: 150))
                for action: StarGiftOnchainOfferDecision in [.accept, .decline, .cancel] {
                    XCTAssertFalse(edited.allows(action, at: 100))
                    XCTAssertFalse(resolution.allows(action, at: 100))
                }
            }
        }
    }

    func testRepliesCannotPerformOfferActionsOrNavigateAcrossChats() throws {
        let remotePeer = PeerId(namespace: Namespaces.Peer.CloudUser, id: ._internalFromInt64Value(1))
        let otherChat = MessageId(peerId: remotePeer, namespace: Namespaces.Message.Cloud, id: 47)
        let original = MessageId(peerId: servicePeerId, namespace: Namespaces.Message.Cloud, id: 47)
        let activeReply = try XCTUnwrap(StarGiftOnchainOfferCard(message: message(fixture(.buyer), id: 48, replyTo: original)))
        XCTAssertNil(activeReply.originalMessageId)
        XCTAssertFalse(activeReply.allows(.cancel, at: 100))

        let unrelatedReply = try XCTUnwrap(StarGiftOnchainOfferCard(message: message(fixture(.declined), id: 48, replyTo: otherChat)))
        XCTAssertNil(unrelatedReply.originalMessageId)
        XCTAssertFalse(unrelatedReply.allows(.accept, at: 100))
    }

    func testOnchainOfferCountdownKeepsTotalHoursForBothRoles() throws {
        let expiresAt: Int32 = 1_800_000_000
        let cases: [(Int32, String)] = [
            (172_800, "48:00:00"),
            (172_332, "47:52:12"),
            (86_400, "24:00:00"),
            (86_399, "23:59:59"),
            (3_599, "00:59:59"),
            (1, "00:00:01")
        ]
        for role: StarGiftOnchainOffer.Flags in [[], .buyer] {
            let offer = try fixture(role, expiresAt: expiresAt)
            for (remaining, countdown) in cases {
                let details = starGiftOnchainOfferDetails(offer, timestamp: expiresAt - remaining)
                XCTAssertEqual(details.split(separator: "\n").last.map(String.init), countdown)
            }
        }
    }

    func testRefundAndFeeAreDisplayedOnlyAfterBackendConfirmation() throws {
        let pending = try fixture([.buyer, .cancelling], refund: 2_000_000_001, fine: 500_000_000)
        let final = try fixture([.buyer, .cancelled], refund: 2_000_000_001, fine: 500_000_000)
        XCTAssertFalse(starGiftOnchainOfferDetails(pending, timestamp: 200).contains("Buyer refund"))
        XCTAssertFalse(starGiftOnchainOfferDetails(pending, timestamp: 200).contains("Cancellation fee"))
        let details = starGiftOnchainOfferDetails(final, timestamp: 200)
        let separator = walletDecimalSeparator
        XCTAssertTrue(details.contains("Buyer refund: 2\(separator)000000001 Gram"), details)
        XCTAssertTrue(details.contains("Cancellation fee: 0\(separator)5 Gram"), details)
    }

    private func applyStrings(_ entries: [LocalizationEntry]) {
        applyUILocalization(.init(primaryComponent: .init(
            languageCode: "en", localizedName: "English",
            localization: .init(version: 0, entries: entries),
            customPluralizationCode: nil
        ), secondaryComponent: nil))
    }
}
