@_spi(Testing) import AccountTestSupport
import AppAnalytics
import Foundation
import InputDataUI
import LoomCore
import LoomTelegram
import LoomTelegramAPI
import SwiftSignalKit
import TelegramContext
import TelegramCore
import TelegramEngineBackend
import XCTest
@testable import StarsUI

final class StarsPageBackendTests: XCTestCase {
    private func makeBackend() throws -> LoomAppDataAccountBackend {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { OfflineAccount.removeAccountDirectory(folder) }
        let account = try OfflineAccount.open(at: folder.path).account
        return LoomAppDataAccountBackend(engine: TelegramEngine(account: account), hooks: LoomAppDataAccountHooks(visibility: .complete()))
    }

    private func makeCall(_ done: ((Result<Value, LoomCallError>) -> Void)? = nil) -> LoomCall {
        if let done { return LoomCall(token: .init(deliver: done)) { _, _ in } }
        return LoomCall(trust: .app) { _, _ in }
    }

    private func observeOnce(_ page: any LoomPageBackend, _ op: LoomAppDataRead, _ args: [Value], _ backend: LoomAppDataAccountBackend, async: Bool = false) throws -> Value? {
        let req = try XCTUnwrap(LoomReadRequest(op, args))
        var result: Value?
        let ready = async ? expectation(description: op.rawValue) : nil
        let stop = try XCTUnwrap(page.observe(req, makeCall(), backend) {
            result = $0.value
            ready?.fulfill()
        })
        if let ready { wait(for: [ready], timeout: 5) }
        stop()
        return result
    }

    func testSubscriptionAndAuctionPages() throws {
        let backend = try makeBackend()
        let call = makeCall()
        let subscription = try XCTUnwrap(StarSubscriptionPage(LoomScreenArguments()))
        XCTAssertNil(subscription.observe(try XCTUnwrap(LoomReadRequest(.billing, [])), call, backend) { _ in })
        XCTAssertEqual(try observeOnce(subscription, .starsSubscription, ["sub-1"], backend), .null)
        XCTAssertTrue(subscription.perform(try XCTUnwrap(LoomActionRequest(.cancelStarsSubscription, ["sub-1", true])), call, backend))
        XCTAssertFalse(subscription.perform(try XCTUnwrap(LoomActionRequest(.dismissNotice, ["setupBirthday"])), call, backend))
        let fulfilled = expectation(description: "fulfil")
        var finish: ((Signal<Never, String>) -> Void)?
        PendingPurchases.shared.run(.init(backend.engine.account, .slug("renew/sub-1")), receive: { (_: Signal<Never, String>?) in }) { finish = $0 }
        XCTAssertTrue(subscription.write(try XCTUnwrap(LoomWriteRequest(.fulfilStarsSubscription, ["sub-1"])), makeCall { if case .failure = $0 { fulfilled.fulfill() } }, backend))
        finish?(.fail("failed"))
        wait(for: [fulfilled], timeout: 5)

        let preview = GiftUpgradePreview(id: 42) { _ in false }
        let auction = try observeOnce(preview, .auction, [42], backend, async: true).flatMap(LoomRecord.init(loomArgument:))
        XCTAssertEqual(auction?["ready"], true)
        XCTAssertEqual(auction?["hasGift"], false)
        let token = LoomCallToken { _ in }
        XCTAssertTrue(preview.write(try XCTUnwrap(LoomWriteRequest(.acquiredGifts, [42])), LoomCall(token: token) { _, _ in }, backend))
        token.cancel()
        XCTAssertFalse(preview.write(try XCTUnwrap(LoomWriteRequest(.fulfilStarsSubscription, ["sub-1"])), call, backend))
    }

    func testGiftSaleAndOfferPages() throws {
        let backend = try makeBackend()
        let gift = StarGift.UniqueGift(id: 1, giftId: 2, title: "Star", number: 1, slug: "Star-1", owner: .name("Owner"), attributes: [], availability: .init(issued: 1, total: 10), giftAddress: nil, resellAmounts: nil, resellForTonOnly: false, releasedBy: nil, valueAmount: nil, valueCurrency: nil, valueUsdAmount: nil, flags: [], themePeerId: nil, peerColor: nil, hostPeerId: nil, minOfferStars: nil, craftChancePermille: nil)
        let sale = GiftSaleRequest(gift: gift, reference: .slug(slug: "Star-1"), profile: nil, refresh: {}, confirmation: nil)
        XCTAssertNil(sale.observe(try XCTUnwrap(LoomReadRequest(.billing, [])), makeCall(), backend) { _ in })
        XCTAssertEqual(try observeOnce(sale, .resaleFloor, ["Star"], backend, async: true), .null)

        let offer = GiftOfferRequest()
        XCTAssertNil(LoomWriteRequest(.sendGiftOffer, ["1", "slug", ["currency": "XTR", "amount": 250, "duration": .int(Int(Int32.max) + 1), "fee": .null]]))
        let failed = expectation(description: "offerFailed")
        var offerError: Value?
        let valid = try XCTUnwrap(LoomWriteRequest(.sendGiftOffer, ["1", "slug", ["currency": "XTR", "amount": 250, "duration": 86400, "fee": .null]]))
        XCTAssertTrue(offer.write(valid, makeCall {
            if case let .failure(error) = $0 { offerError = error.value }
            failed.fulfill()
        }, backend))
        wait(for: [failed], timeout: 5)
        XCTAssertEqual(offerError, "failed")
        var finish: ((Signal<Never, String>) -> Void)?
        PendingPurchases.shared.run(.init(backend.engine.account, .slug("offer/slug")), receive: { (_: Signal<Never, String>?) in }) { finish = $0 }
        XCTAssertTrue(offer.write(valid, makeCall { if case let .failure(error) = $0 { offerError = error.value } }, backend))
        XCTAssertEqual(offerError, "pending")
        finish?(.complete())
        XCTAssertFalse(offer.write(try XCTUnwrap(LoomWriteRequest(.fulfilStarsSubscription, ["sub-1"])), makeCall(), backend))
    }

    func testCheckoutBillingAndCountries() throws {
        let backend = try makeBackend()
        let provider = CheckoutCardProvider("pk_test", true, .stripe)
        XCTAssertNil(provider.observe(try XCTUnwrap(LoomReadRequest(.paymentCountries, [])), makeCall(), backend) { _ in })
        let billing = try XCTUnwrap(try observeOnce(provider, .billing, [], backend).flatMap(LoomRecord.init(loomArgument:)))
        XCTAssertTrue((1...12).contains(billing["month"]?.asInt ?? 0))
        XCTAssertGreaterThanOrEqual(billing["year"]?.asInt ?? 0, 2024)
        XCTAssertNotNil(billing["countries"]?.asList)

        let shipping = CheckoutShippingRequest(.slug("test"), .record([:]), analytics: Analytics.shared.unresolvedContext())
        XCTAssertNotNil(try observeOnce(shipping, .paymentCountries, [], backend)?.asList)

        let bundleDir = FileManager.default.temporaryDirectory.appendingPathComponent("countries-\(UUID().uuidString).bundle")
        try FileManager.default.createDirectory(at: bundleDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: bundleDir) }
        try "+1;US;United States\n+31;NL;Netherlands\n".write(to: bundleDir.appendingPathComponent("countries"), atomically: true, encoding: .utf8)
        let bundle = try XCTUnwrap(Bundle(url: bundleDir))
        XCTAssertEqual(CheckoutCardProvider.billingCountries(from: bundle).asList?.compactMap { LoomRecord(loomArgument: $0)?["id"]?.text }, ["US", "NL"])
    }
}
