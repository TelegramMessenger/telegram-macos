import XCTest
@testable import WidgetEngineXPC

final class WidgetEngineRecoveryTests: XCTestCase {
    func testCompletedScriptNativeFailureIsQuarantinedOnReopen() {
        let recovery = WidgetEngineRecovery()
        for pid: Int32 in [501, 502] {
            let session = WidgetEngineRecoverySession(scope: "deferred", recovery: recovery)
            session.opened(processIdentifier: pid)
            XCTAssertTrue(session.start("deferred native failure"))
            session.taskStarted()
            session.taskCompleted()
            session.failed()
        }
        let reopened = WidgetEngineRecoverySession(scope: "deferred", recovery: recovery)
        reopened.opened(processIdentifier: 503)
        XCTAssertFalse(reopened.start("deferred native failure"))
        XCTAssertTrue(reopened.start("healthy"))
    }

    func testCompletedSharedNativeWorkDoesNotPoisonEitherSession() {
        let recovery = WidgetEngineRecovery()
        for pid: Int32 in [601, 602] {
            let sessions = ["healthy", "deferred native failure"].map { html -> WidgetEngineRecoverySession in
                let session = WidgetEngineRecoverySession(scope: "shared-native", recovery: recovery)
                session.opened(processIdentifier: pid)
                XCTAssertTrue(session.start(html))
                session.taskStarted()
                session.taskCompleted()
                return session
            }
            sessions.reversed().forEach { $0.failed() }
        }
        XCTAssertFalse(recovery.contains("healthy", scope: "shared-native"))
        XCTAssertFalse(recovery.contains("deferred native failure", scope: "shared-native"))
    }

    func testClosedNativeWorkAndUnstartedSessionsAreNotAttributed() {
        let recovery = WidgetEngineRecovery()
        for pid: Int32 in [701, 702] {
            let closed = WidgetEngineRecoverySession(scope: "native-close", recovery: recovery)
            closed.opened(processIdentifier: pid)
            XCTAssertTrue(closed.start("closed"))
            closed.taskStarted()
            closed.taskCompleted()
            closed.closed()
            closed.failed()
            let idle = WidgetEngineRecoverySession(scope: "native-close", recovery: recovery)
            idle.opened(processIdentifier: pid)
            XCTAssertTrue(idle.start("unstarted"))
            idle.failed()
        }
        XCTAssertFalse(recovery.contains("closed", scope: "native-close"))
        XCTAssertFalse(recovery.contains("unstarted", scope: "native-close"))
    }

    func testRendererFirstTeardownQuarantinesTheSoleCrashingWidgetAcrossHelpers() {
        let recovery = WidgetEngineRecovery()
        for pid: Int32 in [801, 802] {
            let culprit = WidgetEngineRecoverySession(scope: "teardown", recovery: recovery)
            culprit.opened(processIdentifier: pid)
            XCTAssertTrue(culprit.start("culprit"))
            culprit.taskStarted()
            XCTAssertEqual(culprit.closing(), pid)
            culprit.failed()
        }
        XCTAssertTrue(recovery.contains("culprit", scope: "teardown"))
    }

    func testEngineFirstTeardownQuarantinesTheSoleCrashingWidgetAcrossHelpers() {
        let recovery = WidgetEngineRecovery()
        for pid: Int32 in [811, 812] {
            let culprit = WidgetEngineRecoverySession(scope: "teardown", recovery: recovery)
            culprit.opened(processIdentifier: pid)
            XCTAssertTrue(culprit.start("culprit"))
            culprit.taskStarted()
            culprit.failed()
            XCTAssertNil(culprit.closing())
        }
        XCTAssertTrue(recovery.contains("culprit", scope: "teardown"))
    }

    func testTeardownInEitherOrderNeverQuarantinesTheHealthySharedWidget() {
        for rendererFirst in [true, false] {
            let recovery = WidgetEngineRecovery()
            for pid: Int32 in [821, 822] {
                let culprit = WidgetEngineRecoverySession(scope: "teardown", recovery: recovery)
                let healthy = WidgetEngineRecoverySession(scope: "teardown", recovery: recovery)
                for session in [culprit, healthy] { session.opened(processIdentifier: pid) }
                XCTAssertTrue(culprit.start("culprit"))
                XCTAssertTrue(healthy.start("healthy"))
                culprit.taskStarted()
                healthy.taskStarted()
                healthy.taskCompleted()
                if rendererFirst {
                    XCTAssertEqual(culprit.closing(), pid)
                    healthy.failed()
                    culprit.failed()
                } else {
                    culprit.failed()
                    XCTAssertNil(culprit.closing())
                    healthy.failed()
                }
            }
            XCTAssertFalse(recovery.contains("healthy", scope: "teardown"))
            XCTAssertFalse(recovery.contains("culprit", scope: "teardown"))
        }
    }

    func testTeardownWithoutAnOpenedStartedSessionReleasesAtOnce() {
        let recovery = WidgetEngineRecovery()
        let unopened = WidgetEngineRecoverySession(scope: "teardown", recovery: recovery)
        XCTAssertTrue(unopened.start("unopened"))
        XCTAssertNil(unopened.closing())
        let unstarted = WidgetEngineRecoverySession(scope: "teardown", recovery: recovery)
        unstarted.opened(processIdentifier: 831)
        XCTAssertNil(unstarted.closing())
        for pid: Int32 in [831, 832] {
            let healthy = WidgetEngineRecoverySession(scope: "teardown", recovery: recovery)
            healthy.opened(processIdentifier: pid)
            XCTAssertTrue(healthy.start("healthy"))
            healthy.taskStarted()
            XCTAssertEqual(healthy.closing(), pid)
            healthy.closed()
            healthy.failed()
        }
        XCTAssertFalse(recovery.contains("healthy", scope: "teardown"))
        XCTAssertEqual(recovery.recordedFailures, 0)
    }

    func testOneProcessFailureCountsOnceForIdenticalContent() {
        let recovery = WidgetEngineRecovery()
        for _ in 0 ..< 8 {
            recovery.record("healthy", scope: "test", processIdentifier: 101, attempt: UUID())
        }
        XCTAssertFalse(recovery.contains("healthy", scope: "test"))
        XCTAssertTrue(recovery.allowsConnection)
        recovery.record("healthy", scope: "test", processIdentifier: 102, attempt: UUID())
        XCTAssertTrue(recovery.contains("healthy", scope: "test"))
    }

    func testAmbiguousSharedProcessFailuresDoNotPoisonAnySession() {
        let recovery = WidgetEngineRecovery()
        for pid: Int32 in [201, 202] {
            let sessions = (0 ..< 3).map { _ in WidgetEngineRecoverySession(scope: "shared", recovery: recovery) }
            for (index, session) in sessions.enumerated() {
                session.opened(processIdentifier: pid)
                XCTAssertTrue(session.start(index == 2 ? "culprit" : "healthy"))
                session.taskStarted()
            }
            sessions.forEach { $0.failed() }
        }
        XCTAssertFalse(recovery.contains("healthy", scope: "shared"))
        XCTAssertFalse(recovery.contains("culprit", scope: "shared"))
    }

    func testSharedFailuresDoNotAttributeTheOnlyActiveSession() {
        let recovery = WidgetEngineRecovery()
        for pid: Int32 in [301, 302] {
            let healthy = WidgetEngineRecoverySession(scope: "shared", recovery: recovery)
            let culprit = WidgetEngineRecoverySession(scope: "shared", recovery: recovery)
            for session in [healthy, culprit] { session.opened(processIdentifier: pid) }
            XCTAssertTrue(healthy.start("healthy"))
            XCTAssertTrue(culprit.start("culprit"))
            culprit.taskStarted()
            healthy.failed()
            culprit.failed()
        }
        XCTAssertFalse(recovery.contains("healthy", scope: "shared"))
        XCTAssertFalse(recovery.contains("culprit", scope: "shared"))
    }

    func testAttributedCallbackFailuresAreIndependentOfTheSharedProcess() {
        let recovery = WidgetEngineRecovery()
        let healthy = WidgetEngineRecoverySession(scope: "shared", recovery: recovery)
        healthy.opened(processIdentifier: 401)
        XCTAssertTrue(healthy.start("healthy"))
        healthy.taskStarted()
        for _ in 0 ..< 2 {
            let culprit = WidgetEngineRecoverySession(scope: "shared", recovery: recovery)
            culprit.opened(processIdentifier: 401)
            XCTAssertTrue(culprit.start("culprit"))
            culprit.taskStarted()
            culprit.failed(attributed: true)
        }
        XCTAssertTrue(recovery.contains("culprit", scope: "shared"))
        healthy.failed()
        XCTAssertFalse(recovery.contains("healthy", scope: "shared"))
    }

    func testAttributedCallbackKillsQuarantineTheirContentWithoutRefusingOtherWidgets() {
        let recovery = WidgetEngineRecovery()
        for index in 0 ..< 8 {
            let culprit = WidgetEngineRecoverySession(scope: "svc|nova", recovery: recovery)
            culprit.opened(processIdentifier: 501)
            XCTAssertTrue(culprit.start("<script>function f(){setTimeout(f,0)}f()</script><!-- \(index) -->"))
            culprit.taskStarted()
            culprit.failed(attributed: true)
        }
        XCTAssertEqual(recovery.recordedFailures, 0)
        XCTAssertTrue(recovery.allowsConnection)
        let innocent = WidgetEngineRecoverySession(scope: "svc|nova", recovery: recovery)
        innocent.opened(processIdentifier: 501)
        XCTAssertTrue(innocent.start("<div>hello</div>"))
        for _ in 0 ..< 2 {
            let repeated = WidgetEngineRecoverySession(scope: "svc|nova", recovery: recovery)
            repeated.opened(processIdentifier: 501)
            XCTAssertTrue(repeated.start("<script>flood()</script>"))
            repeated.failed(attributed: true)
        }
        XCTAssertFalse(WidgetEngineRecoverySession(scope: "svc|nova", recovery: recovery).start("<script>flood()</script>"))
        XCTAssertEqual(recovery.recordedFailures, 0)
    }

    func testProcessFailuresStillCountTowardTheRestartBudget() {
        let recovery = WidgetEngineRecovery()
        for pid: Int32 in 601 ..< 609 {
            let session = WidgetEngineRecoverySession(scope: "svc|nova", recovery: recovery)
            session.opened(processIdentifier: pid)
            XCTAssertTrue(session.start("<div>\(pid)</div>"))
            session.failed()
        }
        XCTAssertEqual(recovery.recordedFailures, 8)
        XCTAssertFalse(recovery.allowsConnection)
    }
}
