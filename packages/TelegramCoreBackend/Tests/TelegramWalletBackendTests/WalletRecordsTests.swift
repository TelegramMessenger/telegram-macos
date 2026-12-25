import LoomCore
import Postbox
import TelegramCore
@testable import TelegramEngineBackend
@testable import TelegramWalletBackend
import WalletContext
import XCTest

final class WalletRecordsTests: XCTestCase {
    private typealias Backend = LoomAppDataAccountBackend

    func testKindOfAGiftOperation() {
        let offer = WalletOnchainGiftAction.Offer(offerAddress: "offer", counterpartyAddress: nil)
        let expected: [(WalletOnchainGiftAction, String)] = [
            (.list, "listed"), (.delist, "delisted"), (.offerCreate(offer, price: 5, amount: 7, serviceFee: 1, expiresAt: nil), "offerSent"),
            (.offerAccept(offer, isBuyer: true, price: 5, serviceFee: 1), "offerAccepted"), (.offerCancel(offer, price: 5, refundAmount: 4, fine: 1), "offerCancelled"),
            (.offerDecline(offer, price: 5, refundAmount: 5), "offerDeclined"), (.offerExpire(offer, price: nil, refundAmount: 5), "offerExpired"),
        ]
        for (action, kind) in expected {
            XCTAssertEqual(Backend.walletOperation(.sample(gift: action)), ["kind": .string(kind)])
        }
        XCTAssertEqual(Backend.walletOperation(.sample(direction: .incoming, gift: .buy)), ["kind": "sold"])
        XCTAssertEqual(Backend.walletOperation(.sample(direction: .outgoing, gift: .buy)), ["kind": "purchased"])
        XCTAssertEqual(Backend.walletOperation(.sample(gift: .changePrice(oldPrice: nil, newPrice: 9))), ["kind": "price", "old": .null, "new": .int(9)])
        XCTAssertEqual(Backend.walletOperation(.sample(gift: .changePrice(oldPrice: 8, newPrice: 9))), ["kind": "price", "old": .int(8), "new": .int(9)])
        XCTAssertEqual(Backend.walletOperation(.sample()), .null)
        XCTAssertEqual(Backend.walletOperation(nil), .null)
    }

    func testAmountsOfAnOffer() {
        let offer = WalletOnchainGiftAction.Offer(offerAddress: "offer", counterpartyAddress: "seller")
        func amounts(_ action: WalletOnchainGiftAction) -> Value { Backend.walletOffer(.sample(gift: action)) }
        XCTAssertEqual(amounts(.offerCreate(offer, price: 50, amount: 57, serviceFee: 2, expiresAt: 90)),
                       ["address": "offer", "counterparty": "seller", "price": .int(50), "funded": .int(57), "serviceFee": .int(2), "expiresAt": .int(90)])
        XCTAssertEqual(amounts(.offerAccept(offer, isBuyer: false, price: 50, serviceFee: 2)),
                       ["address": "offer", "counterparty": "seller", "isBuyer": false, "price": .int(50), "serviceFee": .int(2)])
        XCTAssertEqual(amounts(.offerCancel(offer, price: 50, refundAmount: 49, fine: nil)),
                       ["address": "offer", "counterparty": "seller", "price": .int(50), "refund": .int(49), "fine": .null])
        XCTAssertEqual(amounts(.offerCancel(offer, price: 50, refundAmount: 50, fine: 0)),
                       ["address": "offer", "counterparty": "seller", "price": .int(50), "refund": .int(50), "fine": .int(0)])
        for action in [WalletOnchainGiftAction.offerDecline(offer, price: nil, refundAmount: 50), .offerExpire(offer, price: nil, refundAmount: 50)] {
            XCTAssertEqual(amounts(action), ["address": "offer", "counterparty": "seller", "price": .null, "refund": .int(50)])
        }
        for action in [WalletOnchainGiftAction.buy, .list, .delist, .changePrice(oldPrice: 1, newPrice: 2)] { XCTAssertEqual(amounts(action), .null) }
    }

    func testOtherSideOfATransfer() {
        func party(_ peer: WalletContext.Transaction.Peer) -> Value {
            .record(Backend.walletParty(peer, title: { "title \($0.id.id._internalGetInt64Value())" }, avatar: { "avatar \($0.id._internalGetInt64Value())" }))
        }
        let ann = EnginePeer(.sample(5, "Ann"))
        XCTAssertEqual(party(.user(ann, address: "a", domain: "ann.ton")),
                       ["kind": "user", "address": "a", "name": "title 5", "avatar": "avatar 5", "peerId": .peerKey(ann.id)])
        XCTAssertEqual(party(.address("a", domain: " ann.ton ")), ["kind": "address", "address": "a", "domain": "ann.ton"])
        XCTAssertEqual(party(.address("", domain: "  ")), ["kind": "address", "address": "", "domain": .null])
        XCTAssertEqual(party(.onramp(address: "a", domain: nil, providerName: "Shop")), ["kind": "onramp", "address": "a", "provider": "Shop"])
        XCTAssertEqual(party(.telegramGift(ownProfile: true)), ["kind": "telegramGift", "address": .null, "ownProfile": true])
        XCTAssertEqual(party(.unsupported), ["kind": "unsupported", "address": .null])
    }

    func testStateAndDirectionOfATransfer() {
        XCTAssertEqual([.pending, .failed, .completed].map { Backend.walletStatus(.sample(status: $0)) }, ["pending", "failed", "completed"])
        XCTAssertEqual([.incoming, .outgoing, .unknown].map { Backend.walletDirection(.sample(direction: $0)) }, ["incoming", "outgoing", "unknown"])
        XCTAssertEqual(Backend.walletStatus(nil), "completed")
        XCTAssertEqual(Backend.walletDirection(nil), "outgoing")
    }

    func testFreeTransfersThatAreLeft() {
        XCTAssertEqual(Backend.walletQuota(WalletGaslessInfo(available: true, left: 3, resetAt: 0, minAmount: 100, relayerAddress: "")),
                       ["available": true, "left": .int(3), "minimum": .int(100)])
        XCTAssertEqual(Backend.walletQuota(nil), .null)
    }
}
