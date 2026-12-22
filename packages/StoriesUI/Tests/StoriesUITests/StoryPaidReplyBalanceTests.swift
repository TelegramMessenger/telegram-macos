import XCTest
import SwiftSignalKit
@testable import StoriesUI

final class StoryPaidReplyBalanceTests: XCTestCase {
    func testInputLimitsFollowTheCallAndPaidTier() {
        var state = StoryInteraction.State(messageStarPrice: 10000)
        XCTAssertEqual(state.inputLimits.length, 100000)
        XCTAssertEqual(state.inputLimits.emojis, 100000)
        state.mediaCall = .init()
        for (price, length, emojis) in [(nil, 30, 0), (Int64(9), 30, 0), (10, 60, 1), (99, 80, 2), (500, 200, 7), (10000, 400, 20)] {
            state.messageStarPrice = price
            XCTAssertEqual(state.inputLimits.length, length)
            XCTAssertEqual(state.inputLimits.emojis, emojis)
        }
    }

    func testStealthModeCountsDownOnlyWhileItIsActive() {
        var state = StoryInteraction.State()
        for (until, seconds) in [(nil, nil), (130, 30), (100, nil), (70, nil)] as [(Int32?, Int?)] {
            state.stealthMode = .init(activeUntilTimestamp: until, cooldownUntilTimestamp: nil)
            XCTAssertEqual(state.stealthSeconds(now: 100), seconds)
        }
    }

    func testExactBalanceIsEnough() {
        var count = 0
        let disposable = storyPaidReplyBalanceReady(.single(10), required: 10).start(next: { count += 1 })
        XCTAssertEqual(count, 1); disposable.dispose()
    }

    func testConfirmedTopUpWaitsForAuthoritativeBalanceAndResumesOnlyOnce() {
        let balance = ValuePipe<Int64?>()
        var count = 0
        let disposable = storyPaidReplyBalanceReady(balance.signal(), required: 10).start(next: { count += 1 })
        balance.putNext(nil); balance.putNext(5); balance.putNext(9)
        XCTAssertEqual(count, 0)
        balance.putNext(10); balance.putNext(20)
        XCTAssertEqual(count, 1); disposable.dispose()
    }

    func testClosedStoryCancelsPendingBalanceObservation() {
        let balance = ValuePipe<Int64?>()
        var count = 0
        let disposable = storyPaidReplyBalanceReady(balance.signal(), required: 10).start(next: { count += 1 })
        balance.putNext(0); disposable.dispose(); balance.putNext(10)
        XCTAssertEqual(count, 0)
    }

    func testChangedReplyCannotResumeAfterBalanceArrives() {
        let balance = ValuePipe<Int64?>()
        var current = true, count = 0
        let disposable = storyPaidReplyBalanceReady(balance.signal(), required: 10, isCurrent: { current }).start(next: { count += 1 })
        balance.putNext(5); current = false; balance.putNext(10); current = true; balance.putNext(20)
        XCTAssertEqual(count, 0); disposable.dispose()
    }

    func testInvalidPriceCannotResumeSend() {
        var count = 0, completed = false
        let disposable = storyPaidReplyBalanceReady(.single(100), required: -1).start(next: { count += 1 }, completed: { completed = true })
        XCTAssertEqual(count, 0); XCTAssertTrue(completed); disposable.dispose()
    }
}
