import XCTest
import SwiftSignalKit
@testable import StarsUI

final class StarGiftPurchaseTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        EnglishCatalog.install()
    }

    private enum PurchaseError {
        case failed
    }

    func testSecondSendWhilePurchaseIsInFlightIsRefused() {
        let session = StarPurchaseSession()
        let pending = ValuePipe<Int>()
        var made = 0
        let make: () -> Signal<Int, NoError> = {
            made += 1
            return pending.signal() |> take(1)
        }
        guard let first = starGiftPurchaseSignal(count: 1, session: session, make: make) else {
            return XCTFail()
        }
        let disposable = first.start()
        XCTAssertNil(starGiftPurchaseSignal(count: 1, session: session, make: make))
        XCTAssertEqual(made, 1)
        disposable.dispose()
    }

    func testFailedPurchaseAllowsRetry() {
        let session = StarPurchaseSession()
        var failed = false
        let failing = starGiftPurchaseSignal(count: 1, session: session, make: { Signal<Int, PurchaseError>.fail(.failed) })
        _ = failing?.start(error: { _ in failed = true })
        XCTAssertTrue(failed)
        XCTAssertNotNil(starGiftPurchaseSignal(count: 1, session: session, make: { Signal<Int, PurchaseError>.single(1) }))
    }

    func testSecondBidWhileABidIsInFlightIsRefused() {
        let session = StarPurchaseSession()
        let pending = ValuePipe<Int>()
        guard let first = starGiftPurchaseSignal(count: 1, session: session, closesSessionOnCompletion: false, make: { pending.signal() |> take(1) }) else {
            return XCTFail()
        }
        let disposable = first.start()
        XCTAssertNil(starGiftPurchaseSignal(count: 1, session: session, closesSessionOnCompletion: false, make: { Signal<Int, NoError>.single(1) }))
        disposable.dispose()
    }

    func testPlacedBidLeavesTheSessionOpenForARaise() {
        let session = StarPurchaseSession()
        var completed = false
        _ = starGiftPurchaseSignal(count: 1, session: session, closesSessionOnCompletion: false, make: { Signal<Int, NoError>.single(1) })?.start(completed: { completed = true })
        XCTAssertTrue(completed)
        XCTAssertNotNil(starGiftPurchaseSignal(count: 1, session: session, closesSessionOnCompletion: false, make: { Signal<Int, NoError>.single(2) }))
    }

    func testBidThatOpensTheTopUpScreenReleasesTheSession() {
        let session = StarPurchaseSession()
        _ = starGiftPurchaseSignal(count: 1, session: session, closesSessionOnCompletion: false, make: { Signal<Int, NoError>.complete() })?.start()
        XCTAssertNotNil(starGiftPurchaseSignal(count: 1, session: session, closesSessionOnCompletion: false, make: { Signal<Int, NoError>.single(1) }))
    }

    func testCompletedPurchaseBuysEachGiftOnceAndClosesTheSession() {
        let session = StarPurchaseSession()
        var made = 0
        var values: [Int] = []
        var completed = false
        let purchase = starGiftPurchaseSignal(count: 3, session: session, make: { () -> Signal<Int, NoError> in
            made += 1
            return .single(made)
        })
        _ = purchase?.start(next: { values.append($0) }, completed: { completed = true })
        XCTAssertTrue(completed)
        XCTAssertEqual(made, 3)
        XCTAssertEqual(values, [1, 2, 3])
        XCTAssertNil(starGiftPurchaseSignal(count: 1, session: session, make: { Signal<Int, NoError>.single(1) }))
    }
}
