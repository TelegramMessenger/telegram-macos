import XCTest
@testable import WidgetEngineXPC

final class WidgetEngineRecoveryTests: XCTestCase {
    private func openSession(_ recovery: WidgetEngineRecovery, scope: String, generation: UInt64, html: String, startTask: Bool = true, completeTask: Bool = false) -> WidgetEngineRecoverySession {
        let s = WidgetEngineRecoverySession(scope: scope, recovery: recovery)
        s.opened(generation: generation)
        XCTAssertTrue(s.start(html))
        if startTask { s.taskStarted() }
        if completeTask { s.taskCompleted() }
        return s
    }

    func testSessionBridgeForwardsLifecycleAndTeardownToRust() {
        let recovery = WidgetEngineRecovery()
        let unopened = WidgetEngineRecoverySession(scope: "bridge", recovery: recovery)
        XCTAssertTrue(unopened.start("unopened"))
        XCTAssertFalse(unopened.closing())
        let unstarted = WidgetEngineRecoverySession(scope: "bridge", recovery: recovery)
        unstarted.opened(generation: 1)
        XCTAssertFalse(unstarted.closing())
        for generation: UInt64 in [1, 2] {
            let closed = openSession(recovery, scope: "bridge", generation: generation, html: "closed", completeTask: true)
            XCTAssertTrue(closed.closing())
            closed.closed()
            closed.failed()
        }
        XCTAssertFalse(recovery.contains("closed", scope: "bridge"))
        XCTAssertEqual(recovery.recordedFailures, 0)
        for generation: UInt64 in [3, 4] {
            openSession(recovery, scope: "bridge", generation: generation, html: "unstarted", startTask: false).failed()
        }
        XCTAssertFalse(recovery.contains("unstarted", scope: "bridge"))
        XCTAssertEqual(recovery.recordedFailures, 2)
        for generation: UInt64 in [5, 6] {
            let crashed = openSession(recovery, scope: "bridge", generation: generation, html: "crashing", completeTask: true)
            if generation == 5 { XCTAssertTrue(crashed.closing()); crashed.failed() } else { crashed.failed(); XCTAssertFalse(crashed.closing()) }
        }
        let next = WidgetEngineRecoverySession(scope: "bridge", recovery: recovery)
        next.opened(generation: 7)
        XCTAssertFalse(next.start("crashing"))
        XCTAssertTrue(next.start("healthy"))
        for _ in 0 ..< 2 { openSession(recovery, scope: "bridge", generation: 7, html: "attributed", startTask: false).failed(attributed: true) }
        XCTAssertTrue(recovery.contains("attributed", scope: "bridge"))
        XCTAssertEqual(recovery.recordedFailures, 4)
        XCTAssertTrue(recovery.allowsConnection)
    }
}
