import LoomCore
import XCTest
import SwiftSignalKit
@testable import StarsRules

final class StarGiftPurchaseTests: XCTestCase {
    func testConcurrentGiftAndBidAttemptsAreRefused() throws {
        for bid in [false, true] {
            let session = StarPurchaseSession()
            let pending = ValuePipe<Int>()
            var made = 0
            let make: () -> Signal<Int, NoError> = {
                made += 1
                return pending.signal() |> take(1)
            }
            let first = try XCTUnwrap(starGiftPurchaseSignal(count: 1, session: session, closesSessionOnCompletion: !bid, make: make))
            let disposable = first.start()
            defer { disposable.dispose() }
            XCTAssertNil(starGiftPurchaseSignal(count: 1, session: session, closesSessionOnCompletion: !bid, make: bid ? { .single(1) } : make))
            XCTAssertEqual(made, 1)
        }
    }

    func testAnOrderAndABidFinishOnceAfterTheirScreenIsGone() throws {
        for (count, answered, bid) in [(3, 1, false), (3, 0, false), (1, 0, true)] {
            let session = StarPurchaseSession(), answers = ValuePipe<Int>()
            var sent = 0, paid = 0, ended = 0, shown = 0
            let purchase = try XCTUnwrap(starGiftPurchaseSignal(count: count, session: session, closesSessionOnCompletion: !bid, finished: { ended += 1 }) {
                deferred { () -> Signal<Int, NoError> in
                    sent += 1
                    return answers.signal() |> take(1) |> afterNext { _ in paid += 1 }
                }
            })
            let screen = LoomCallToken { _ in shown += 1 }, call = LoomCall(token: screen) { _, _ in }
            call.onCancel(purchase.start(completed: { call.reply() }).dispose)
            for _ in 0 ..< answered { answers.putNext(1) }
            screen.cancel()
            XCTAssertNil(session.begin())
            for _ in answered ... count { answers.putNext(1) }
            XCTAssertEqual([sent, paid, ended, shown], [count, count, 1, 0])
            XCTAssertEqual(session.begin() != nil, bid)
        }
    }

    func testOnlySuccessfulGiftPurchasesCloseTheSession() {
        let cases: [(bid: Bool, failed: Bool, count: Int, values: [Int], retry: Int)] = [
            (false, true, 1, [], 1),
            (true, false, 1, [1], 2),
            (true, false, 1, [], 1),
            (false, false, 3, [1, 2, 3], 1)
        ]
        for item in cases {
            let session = StarPurchaseSession()
            var made = 0
            var values: [Int] = []
            var completed: Bool?
            let make: () -> Signal<Int, String> = {
                made += 1
                if item.failed { return .fail("failed") }
                return item.values.isEmpty ? .complete() : .single(made)
            }
            let purchase = item.bid ? starGiftPurchaseSignal(count: item.count, session: session, closesSessionOnCompletion: false, make: make)
                                   : starGiftPurchaseSignal(count: item.count, session: session, make: make)
            _ = purchase?.start(next: { values.append($0) }, error: { _ in completed = false }, completed: { completed = true })
            XCTAssertEqual(completed, !item.failed)
            XCTAssertEqual(made, item.count)
            XCTAssertEqual(values, item.values)
            let retry = starGiftPurchaseSignal(count: 1, session: session, closesSessionOnCompletion: !item.bid, make: { Signal<Int, String>.single(item.retry) })
            XCTAssertEqual(retry != nil, item.bid || item.failed)
        }
    }
}
