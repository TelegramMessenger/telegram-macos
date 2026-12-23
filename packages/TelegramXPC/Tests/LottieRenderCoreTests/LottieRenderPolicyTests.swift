import LottieRenderCore
import PlatformServices
import XCTest

final class LottieRenderPolicyTests: XCTestCase {
    private var now: TimeInterval = 100
    private typealias Policy = LottieRenderPolicy

    private func makePolicy() -> Policy {
        let policy = Policy()
        policy.clock = { [unowned self] in now }
        return policy
    }

    func testABlamedAnimationStaysDisabledAndSaturationFailsClosed() {
        for error in [IsolatedServiceError.crashed, .timeLimitExceeded, .invalidReply] {
            let policy = makePolicy()
            policy.maximumRecords = 2
            policy.charge(error, to: 1, crash: 0, while: "drawing it")
            policy.recordCleanLoop(1, since: now + 1)
            for other in 10 ..< 20 { policy.recordFailure(other) }
            now += 7 * 24 * 3600
            XCTAssertTrue(policy.hasTerminalFailure(1) && policy.isPoisoned(1))
            XCTAssertFalse(policy.hasTerminalFailure(2))
        }
        let capped = makePolicy()
        for key in 0 ... Policy.maximumTerminalPayloads { capped.recordCulprit(key, "test") }
        XCTAssertTrue(capped.hasTerminalFailure(0) && capped.hasTerminalFailure(.max))
    }

    func testBystandersAreOnlySuspectedAndOneCrashStrikesOnce() {
        let policy = makePolicy()
        for error in [IsolatedServiceError.unavailable, .overloaded, .cancelled, .deadlineExceeded, .rejected(.internalError), .invalidRequest] {
            policy.charge(error, to: 1, crash: 0, while: "drawing it")
        }
        XCTAssertEqual([policy.failureCount(1), policy.suspicionCount(1)], [0, 0])
        for _ in 0 ..< 3 { policy.charge(.connectionLost, to: 1, crash: 0, while: "drawing it") }
        XCTAssertEqual([policy.failureCount(1), policy.suspicionCount(1)], [0, 1])
        policy.charge(.connectionLost, to: 2, crash: 1, while: "drawing it")
        policy.charge(.connectionLost, to: 1, crash: 2, while: "drawing it")
        policy.charge(.protocolViolation(.invalidHeader), to: 2, crash: 2, while: "drawing it")
        XCTAssertEqual([policy.failureCount(1), policy.suspicionCount(1)], [1, 0])
        XCTAssertEqual([policy.failureCount(2), policy.suspicionCount(2)], [0, 1])
        policy.charge(.connectionLost, to: 2, crash: 3, while: "drawing it")
        XCTAssertEqual(policy.failureCount(2), 1)
        XCTAssertFalse(policy.hasTerminalFailure(1) || policy.hasTerminalFailure(2))
    }

    func testRepeatedFailuresBlockForLongerEachTime() {
        let policy = makePolicy()
        for _ in 0 ..< Policy.failuresBeforePoisoned { XCTAssertFalse(policy.isPoisoned(1)); policy.recordFailure(1) }
        for factor in [1, 2, 4, 8, 16, 32, 40, 40] as [TimeInterval] {
            now += Policy.poisonBase * factor - 1
            XCTAssertTrue(policy.isPoisoned(1))
            now += 1
            XCTAssertFalse(policy.isPoisoned(1))
            policy.recordFailure(1)
        }
        policy.recordCleanLoop(1, since: now)
        XCTAssertTrue(policy.isPoisoned(1))
        policy.recordCleanLoop(1, since: now + 1)
        XCTAssertEqual(policy.failureCount(1), 0)
    }

    func testSlowRendersAreStrikes() {
        let policy = makePolicy()
        for duration in [Double.nan, .infinity, -5, LottieRenderLimits.slowFrame * 2] { XCTAssertFalse(policy.recordSlowRender(1, duration: duration, frames: 2)) }
        XCTAssertFalse(policy.recordSlowRender(1, duration: 9, frames: 0))
        XCTAssertEqual(policy.failureCount(1), 0)
        XCTAssertTrue(policy.recordSlowRender(1, duration: LottieRenderLimits.slowFrame * 2 + 0.01, frames: 2))
        XCTAssertEqual(policy.failureCount(1), 1)
    }

    func testRecordsExpireAndStayBounded() {
        let policy = makePolicy()
        policy.recordLifetime = 10
        policy.maximumRecords = 8
        for key in 0 ..< 40 { policy.recordFailure(key); now += 1 }
        XCTAssertLessThanOrEqual(policy.recordCount, 8)
        XCTAssertEqual([policy.failureCount(39), policy.failureCount(0)], [1, 0])
        for _ in 0 ..< Policy.failuresBeforePoisoned { policy.recordFailure(1000) }
        now += 11
        XCTAssertEqual(policy.failureCount(39), 0)
        XCTAssertTrue(policy.isPoisoned(1000))
        now += Policy.poisonBase
        XCTAssertFalse(policy.isPoisoned(1000))
        XCTAssertEqual(policy.failureCount(1000), 0)
    }
}
