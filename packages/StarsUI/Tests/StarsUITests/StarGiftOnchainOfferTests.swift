import Foundation
import XCTest
import Postbox
import TelegramCore
@testable import StarsUI

final class StarGiftOnchainOfferTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        EnglishCatalog.install()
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

    func testOnlyValidNanoTONAndSupportedDurations() {
        XCTAssertEqual(starGiftOnchainOfferAmount("1"), 1_000_000_000)
        XCTAssertEqual(starGiftOnchainOfferAmount("4,123456789"), 4_123_456_789)
        XCTAssertEqual(starGiftOnchainOfferAmount("1000000"), 1_000_000_000_000_000)
        for input in ["0.999999999", "1000000.000000001", "-1", "nan", "2e5", "1.1234567890", "99999999999999999999999"] {
            XCTAssertNil(starGiftOnchainOfferAmount(input), input)
        }
        XCTAssertEqual(starGiftOnchainOfferDurations, [21600, 43200, 86400, 129600, 172800, 259200])
    }

    func testPerGiftMinimumMatchesTheOfferFloorOnIOS() {
        XCTAssertEqual(starGiftOnchainOfferMinimum(nil), 1_000_000_000)
        XCTAssertEqual(starGiftOnchainOfferMinimum(500_000_000), 1_000_000_000)
        XCTAssertEqual(starGiftOnchainOfferMinimum(2_500_000_000), 2_500_000_000)
        XCTAssertEqual(starGiftOnchainOfferMinimum(11_890_000_000), 11_900_000_000)
        XCTAssertEqual(starGiftOnchainOfferMinimum(11_990_000_000), 12_000_000_000)

        let minimum = starGiftOnchainOfferMinimum(2_500_000_001)
        XCTAssertEqual(minimum, 2_600_000_000)
        XCTAssertNil(starGiftOnchainOfferAmount("2.500000001", minimum: minimum))
        XCTAssertNil(starGiftOnchainOfferAmount("2.599999999", minimum: minimum))
        XCTAssertEqual(starGiftOnchainOfferAmount("2,6", minimum: minimum), minimum)
        XCTAssertEqual(starGiftOnchainOfferAmount("2.600000001", minimum: minimum), minimum + 1)
        XCTAssertNil(starGiftOnchainOfferAmount("1000000", minimum: starGiftOnchainOfferMinimum(Int64.max)))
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

    func testRequestErrorsMatchTheWalletOfferFailureRoutes() {
        XCTAssertEqual(StarGiftOnchainOfferRequestFailure(code: 400, description: "WALLET_REQUIRED"), .walletSetup)
        XCTAssertEqual(StarGiftOnchainOfferRequestFailure(code: 400, description: "OFFER_ALREADY_ACTIVE"), .message(L.starGift.onchainOfferErrorAlreadyActive))
        XCTAssertEqual(StarGiftOnchainOfferRequestFailure(code: 400, description: "OFFER_INTENT_CONFLICT"), .message(L.starGift.onchainOfferErrorInProgress))
        XCTAssertEqual(StarGiftOnchainOfferRequestFailure(code: 400, description: "GIFT_NOT_MINTED"), .message(L.starGift.onchainOfferErrorNotMinted))
        XCTAssertEqual(StarGiftOnchainOfferRequestFailure(code: 400, description: "GIFT_RESALE_ACTIVE"), .message(L.starGift.onchainOfferErrorOnSale))
        XCTAssertEqual(StarGiftOnchainOfferRequestFailure(code: 400, description: "GIFT_NOT_OWNER"), .message(L.starGift.onchainOfferErrorNotOwner))
        XCTAssertEqual(StarGiftOnchainOfferRequestFailure(code: 400, description: "PRICE_INVALID"), .message(L.starGift.onchainOfferErrorPrice))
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

    func testPlatformFeeUsesGrossNanogramsWithoutOverflow() {
        XCTAssertEqual(starGiftOnchainPlatformFee(111_000_000_000, basisPoints: 200), 2_220_000_000)
        XCTAssertEqual(starGiftOnchainPlatformFee(4_123_456_789, basisPoints: 500), 206_172_839)
        XCTAssertEqual(starGiftOnchainPlatformFee(4_123_456_789, basisPoints: 237), 97_725_925)
        XCTAssertEqual(starGiftOnchainPlatformFee(Int64.max, basisPoints: 10_000), Int64.max)
        XCTAssertEqual(starGiftOnchainPlatformFee(111, basisPoints: -1), 0)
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
        let separator = Locale.current.decimalSeparator ?? "."
        XCTAssertTrue(details.contains("Buyer refund: 2\(separator)000000001 Gram"))
        XCTAssertTrue(details.contains("Cancellation fee: 0\(separator)5 Gram"))
    }
}
