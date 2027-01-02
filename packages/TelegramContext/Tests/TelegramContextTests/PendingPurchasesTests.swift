import XCTest
import SwiftSignalKit
import TelegramCore
@testable import TelegramContext

final class PendingPurchasesTests: XCTestCase {
    func testCloseReopenLateReplyAndStaleCallback() throws {
        let queue = PendingPurchases(), keys = [PendingPurchases.Key(accountID: 1, .slug("test")), prepaid()]
        for (key, paid) in keys.flatMap({ [($0, true), ($0, false)] }) {
            var answers: [Bool?] = [], starts = 0, answer: ((Bool) -> Void)?
            func pay() {
                queue.run(key, receive: { answers.append($0) }) { starts += 1; answer = $0 }
            }
            pay()
            let original = try XCTUnwrap(answer)
            pay()
            XCTAssertEqual(starts, 1)
            original(paid)
            XCTAssertEqual(answers, [paid, paid])
            pay()
            original(!paid)
            XCTAssertEqual(starts, 2)
            answer?(!paid)
            XCTAssertEqual(answers, [paid, paid, !paid])
        }
    }

    func testClosingGiftAndBidSubscriptionsDoesNotCancelThePurchase() {
        let peer = EnginePeer.Id(1), queue = PendingPurchases()
        let gift = BotPaymentInvoiceSource.starGift(hideName: false, includeUpgrade: false, peerId: peer, giftId: 2, text: nil, entities: nil)
        let bid = BotPaymentInvoiceSource.starGiftAuctionBid(update: false, hideName: true, peerId: peer, giftId: 2, bidAmount: 7, text: nil, entities: nil)
        for source in [gift, bid, .stars(option: .init(count: 5, storeProductId: nil, currency: "USD", amount: 1, isExtended: false), peerId: nil)] {
            let pipe = ValuePipe<Int>(), key = PendingPurchases.Key(accountID: 1, source)
            var starts = 0, values: [Int] = []
            let pay = queue.payment(key, blocked: .single(-1)) { starts += 1; return pipe.signal() }
            pay.start(next: { values.append($0) }).dispose()
            let reopened = pay.start(next: { values.append($0) })
            pipe.putNext(1)
            XCTAssertEqual(values, [1])
            XCTAssertEqual(starts, 1)
            reopened.dispose()
        }
    }

    private func prepaid(_ id: Int64 = 3, channel: Int64 = 2, account: Int64 = 1, terms: Int64 = 1) -> PendingPurchases.Key {
        .init(accountID: account, channel: EnginePeer.Id(channel), prepaid: id, selection: [terms])
    }

    private func topUp(_ count: Int64, account: Int64 = 1) -> PendingPurchases.Key {
        .init(accountID: account, .stars(option: .init(count: count, storeProductId: nil, currency: "USD", amount: 1, isExtended: false), peerId: nil))
    }

    func testChangingTheOfferCannotStartOrClaimThePendingPurchase() {
        let offers = [(topUp(1), topUp(2), topUp(1, account: 2)), (.init(accountID: 1, .slug("gift"), quantity: 1), .init(accountID: 1, .slug("gift"), quantity: 2), .init(accountID: 1, .slug("other")))] + [prepaid(account: 2), prepaid(channel: 3), prepaid(4)].map { (prepaid(), prepaid(terms: 2), $0) }
        for (first, changed, elsewhere) in offers {
            let queue = PendingPurchases()
            var finish: ((Bool) -> Void)?, results: [Bool?] = []
            queue.run(first, receive: { results.append($0) }) { finish = $0 }
            queue.run(changed, receive: { results.append($0) }) { _ in XCTFail() }
            queue.run(elsewhere, receive: { results.append($0) }) { $0(false) }
            finish?(true)
            XCTAssertEqual(results, [nil, false, true])
        }
    }

    func testUnansweredTopUpRefusesEveryOtherBundleUntilLateReply() {
        let queue = PendingPurchases(), pipe = ValuePipe<String>()
        var replies: [String] = [], starts = 0
        func buy(_ count: Int64) -> Disposable {
            queue.payment(topUp(count), blocked: .single("pending")) {
                starts += 1
                return pipe.signal()
            }.start(next: { replies.append($0) })
        }
        buy(250).dispose()
        let reopened = buy(250)
        for count: Int64 in [500, 1000, 2500] { buy(count).dispose() }
        XCTAssertEqual(replies, ["pending", "pending", "pending"])
        XCTAssertEqual(starts, 1)
        pipe.putNext("paid")
        XCTAssertEqual(replies.last, "paid")
        reopened.dispose()
        buy(500).dispose()
        XCTAssertEqual(starts, 2)
        pipe.putNext("paid")
    }

    func testAnItemWaitsUntilItsLateErrorAndOthersDoNot() {
        func key(_ slug: String, account: Int64 = 1) -> PendingPurchases.Key { .init(accountID: account, .slug(slug)) }
        let queue = PendingPurchases(), pipe = ValuePipe<Int>()
        _ = queue.payment(key("resale/a"), blocked: Signal<Int, NSError>.never()) { pipe.signal() |> castError(NSError.self) |> mapToSignal { _ -> Signal<Int, NSError> in .fail(NSError(domain: "late", code: 0)) } }.start(error: { _ in })
        XCTAssertTrue(queue.waits(key("resale/a")))
        XCTAssertFalse(queue.waits(key("resale/b")))
        XCTAssertFalse(queue.waits(key("resale/a", account: 2)))
        pipe.putNext(0)
        XCTAssertFalse(queue.waits(key("resale/a")))
    }

    func testFreshCoordinatorCanStartAnUnansweredPurchaseAgain() {
        let key = topUp(250), original = PendingPurchases(), restarted = PendingPurchases()
        var starts = 0, results: [Bool?] = []
        original.run(key, receive: { results.append($0) }) { _ in starts += 1 }
        XCTAssertFalse(restarted.run(key, receive: { (_: Bool?) in XCTFail() }))
        restarted.run(key, receive: { results.append($0) }) { starts += 1; $0(true) }
        XCTAssertEqual(starts, 2)
        XCTAssertEqual(results, [true])
    }
}
