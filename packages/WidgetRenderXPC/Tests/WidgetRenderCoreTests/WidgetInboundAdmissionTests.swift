import XCTest
import WidgetRenderContract

final class WidgetInboundAdmissionTests: XCTestCase {
    func testTheRateLimitsMessagesAndBytesPerSecond() {
        var messages = WidgetInboundRate()
        for _ in 0 ..< WidgetInboundRate.maxMessagesPerSecond {
            XCTAssertTrue(messages.allows(1, now: 10))
        }
        XCTAssertFalse(messages.allows(1, now: 10.9))
        XCTAssertTrue(messages.allows(1, now: 11))

        var bytes = WidgetInboundRate()
        XCTAssertTrue(bytes.allows(WidgetInboundRate.maxBytesPerSecond, now: 10))
        XCTAssertFalse(bytes.allows(1, now: 10))
        XCTAssertTrue(bytes.allows(1, now: 11))
    }

    func testTheBudgetTripsForGoodWhenEitherLimitIsPassed() {
        let blocks = WidgetMainBudget()
        for _ in 0 ..< WidgetMainBudget.maxBlocks {
            XCTAssertTrue(blocks.take(1))
        }
        XCTAssertFalse(blocks.isTripped)
        XCTAssertFalse(blocks.take(1))
        XCTAssertTrue(blocks.isTripped)
        blocks.give(1)
        XCTAssertFalse(blocks.take(1))
        XCTAssertEqual(blocks.pending.blocks, WidgetMainBudget.maxBlocks - 1)

        let bytes = WidgetMainBudget()
        XCTAssertTrue(bytes.take(WidgetMainBudget.maxBytes))
        bytes.give(WidgetMainBudget.maxBytes)
        XCTAssertTrue(bytes.take(WidgetMainBudget.maxBytes))
        XCTAssertFalse(bytes.take(1))
        XCTAssertEqual(bytes.pending.bytes, WidgetMainBudget.maxBytes)
    }

    func testAnswersWaitForTheSizesBeforeThem() {
        var held = WidgetHeldSizes<String>()
        XCTAssertFalse(held.hold(answer: "early"))
        held.hold(size: "first")
        held.hold(size: "second")
        XCTAssertTrue(held.hold(answer: "answer"))
        XCTAssertEqual(held.releaseSizes(upTo: 1), ["first"])
        XCTAssertEqual(held.releaseAnswers(), [])
        XCTAssertEqual(held.releaseSizes(upTo: 1), [])
        XCTAssertEqual(held.releaseSizes(upTo: 2), ["second"])
        XCTAssertTrue(held.isEmpty)
        XCTAssertEqual(held.releaseAnswers(), ["answer"])
        XCTAssertEqual(held.releaseAnswers(), [])
    }

    func testOnlyTheLatestSizesAreHeldAndTheyKeepTheirNumbers() {
        var held = WidgetHeldSizes<Int>()
        let count = WidgetHeldSizes<Int>.limit + 2
        for number in 1 ... count {
            held.hold(size: number)
        }
        XCTAssertEqual(held.releaseSizes(upTo: 2), [])
        XCTAssertEqual(held.releaseSizes(upTo: 3), [3])
        XCTAssertEqual(held.releaseSizes(), Array(4 ... count))
    }
}
