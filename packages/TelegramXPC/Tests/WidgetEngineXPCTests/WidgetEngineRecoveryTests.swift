import XCTest
@testable import WidgetEngineXPC

final class WidgetEngineRecoveryTests: XCTestCase {
    private func openSession(_ recovery: WidgetEngineRecovery, scope: String, pid: Int32, html: String, startTask: Bool = true, completeTask: Bool = false) -> WidgetEngineRecoverySession {
        let s = WidgetEngineRecoverySession(scope: scope, recovery: recovery)
        s.opened(processIdentifier: pid)
        XCTAssertTrue(s.start(html))
        if startTask { s.taskStarted() }
        if completeTask { s.taskCompleted() }
        return s
    }

    func testCompletedNativeFailuresAndSharedOrClosedAttribution() {
        let r1 = WidgetEngineRecovery()
        for pid: Int32 in [501, 502] { openSession(r1, scope: "deferred", pid: pid, html: "deferred native failure", completeTask: true).failed() }
        let reopened = WidgetEngineRecoverySession(scope: "deferred", recovery: r1)
        reopened.opened(processIdentifier: 503)
        XCTAssertFalse(reopened.start("deferred native failure"))
        XCTAssertTrue(reopened.start("healthy"))

        let r2 = WidgetEngineRecovery()
        for pid: Int32 in [601, 602] {
            let sessions = ["healthy", "deferred native failure"].map { openSession(r2, scope: "shared-native", pid: pid, html: $0, completeTask: true) }
            sessions.reversed().forEach { $0.failed() }
        }
        XCTAssertFalse(r2.contains("healthy", scope: "shared-native") || r2.contains("deferred native failure", scope: "shared-native"))

        let r3 = WidgetEngineRecovery()
        for pid: Int32 in [701, 702] {
            let closed = openSession(r3, scope: "native-close", pid: pid, html: "closed", completeTask: true)
            closed.closed(); closed.failed()
            openSession(r3, scope: "native-close", pid: pid, html: "unstarted", startTask: false).failed()
        }
        XCTAssertFalse(r3.contains("closed", scope: "native-close") || r3.contains("unstarted", scope: "native-close"))
    }

    func testTeardownOrderingSoleQuarantineAndSharedSafety() {
        for rendererFirst in [true, false] {
            let sole = WidgetEngineRecovery()
            for pid: Int32 in [801, 802] {
                let c = openSession(sole, scope: "teardown", pid: pid, html: "culprit")
                if rendererFirst { XCTAssertEqual(c.closing(), pid); c.failed() } else { c.failed(); XCTAssertNil(c.closing()) }
            }
            XCTAssertTrue(sole.contains("culprit", scope: "teardown"))

            let shared = WidgetEngineRecovery()
            for pid: Int32 in [821, 822] {
                let c = openSession(shared, scope: "teardown", pid: pid, html: "culprit")
                let h = openSession(shared, scope: "teardown", pid: pid, html: "healthy", completeTask: true)
                if rendererFirst { XCTAssertEqual(c.closing(), pid); h.failed(); c.failed() }
                else { c.failed(); XCTAssertNil(c.closing()); h.failed() }
            }
            XCTAssertFalse(shared.contains("healthy", scope: "teardown") || shared.contains("culprit", scope: "teardown"))
        }

        let r = WidgetEngineRecovery()
        let unopened = WidgetEngineRecoverySession(scope: "teardown", recovery: r)
        XCTAssertTrue(unopened.start("unopened")); XCTAssertNil(unopened.closing())
        let unstarted = WidgetEngineRecoverySession(scope: "teardown", recovery: r)
        unstarted.opened(processIdentifier: 831); XCTAssertNil(unstarted.closing())
        for pid: Int32 in [831, 832] {
            let h = openSession(r, scope: "teardown", pid: pid, html: "healthy")
            XCTAssertEqual(h.closing(), pid); h.closed(); h.failed()
        }
        XCTAssertFalse(r.contains("healthy", scope: "teardown"))
        XCTAssertEqual(r.recordedFailures, 0)
    }

    func testProcessDeduplicationAmbiguityAttributedKillsAndRestartBudget() {
        let dedup = WidgetEngineRecovery()
        for _ in 0 ..< 8 { dedup.record("healthy", scope: "test", processIdentifier: 101, attempt: UUID()) }
        XCTAssertFalse(dedup.contains("healthy", scope: "test")); XCTAssertTrue(dedup.allowsConnection)
        dedup.record("healthy", scope: "test", processIdentifier: 102, attempt: UUID())
        XCTAssertTrue(dedup.contains("healthy", scope: "test"))

        let amb = WidgetEngineRecovery()
        for pid: Int32 in [201, 202] {
            (0 ..< 3).map { openSession(amb, scope: "shared", pid: pid, html: $0 == 2 ? "culprit" : "healthy") }.forEach { $0.failed() }
        }
        XCTAssertFalse(amb.contains("healthy", scope: "shared") || amb.contains("culprit", scope: "shared"))

        let singleActive = WidgetEngineRecovery()
        for pid: Int32 in [301, 302] {
            let h = openSession(singleActive, scope: "shared", pid: pid, html: "healthy", startTask: false)
            let c = openSession(singleActive, scope: "shared", pid: pid, html: "culprit")
            h.failed(); c.failed()
        }
        XCTAssertFalse(singleActive.contains("healthy", scope: "shared") || singleActive.contains("culprit", scope: "shared"))

        let attr = WidgetEngineRecovery()
        let healthy = openSession(attr, scope: "shared", pid: 401, html: "healthy")
        for _ in 0 ..< 2 { openSession(attr, scope: "shared", pid: 401, html: "culprit").failed(attributed: true) }
        XCTAssertTrue(attr.contains("culprit", scope: "shared"))
        healthy.failed()
        XCTAssertFalse(attr.contains("healthy", scope: "shared"))

        let kills = WidgetEngineRecovery()
        for i in 0 ..< 8 { openSession(kills, scope: "svc|nova", pid: 501, html: "<script>f()</script><!-- \(i) -->").failed(attributed: true) }
        XCTAssertEqual(kills.recordedFailures, 0); XCTAssertTrue(kills.allowsConnection)
        _ = openSession(kills, scope: "svc|nova", pid: 501, html: "<div>hello</div>", startTask: false)
        for _ in 0 ..< 2 { openSession(kills, scope: "svc|nova", pid: 501, html: "<script>flood()</script>", startTask: false).failed(attributed: true) }
        XCTAssertFalse(WidgetEngineRecoverySession(scope: "svc|nova", recovery: kills).start("<script>flood()</script>"))
        XCTAssertEqual(kills.recordedFailures, 0)

        let budget = WidgetEngineRecovery()
        for pid: Int32 in 601 ..< 609 { openSession(budget, scope: "svc|nova", pid: pid, html: "<div>\(pid)</div>", startTask: false).failed() }
        XCTAssertEqual(budget.recordedFailures, 8); XCTAssertFalse(budget.allowsConnection)
    }
}
