import XCTest
@testable import HTMLBubblePolicy

final class HTMLWidgetStopsTests: XCTestCase {
    private let tooManyOps = "too many ops"
    private let tooMuchMainTime = "too much main time"

    private func made(restarts: [TimeInterval] = []) -> HTMLWidgetRecovery {
        var recovery = HTMLWidgetRecovery(hostStops: [tooManyOps, tooMuchMainTime])
        for time in restarts {
            XCTAssertTrue(recovery.restart(at: time))
        }
        return recovery
    }

    private func step(_ reason: String?, restarts: [TimeInterval] = [], restarting: Bool = false) -> HTMLWidgetRecovery.Step {
        var recovery = made(restarts: restarts)
        return recovery.step(after: reason, restarting: restarting, at: 1000)
    }

    func testOnlyWidgetsWithScriptShowTheStoppedBadge() {
        XCTAssertFalse(HTMLWidgetStops.needsScript("<table><tr><td style=\"opacity:.6\">Mon</td><td>3</td></tr></table>"))
        XCTAssertFalse(HTMLWidgetStops.needsScript("<p>Scripts are described here, but none runs</p>"))
        XCTAssertFalse(HTMLWidgetStops.needsScript("<scripted-tag>text</scripted-tag><p once upon=1>"))
        XCTAssertTrue(HTMLWidgetStops.needsScript("<p id=p></p><script>p.textContent=1</script>"))
        XCTAssertTrue(HTMLWidgetStops.needsScript("<SCRIPT type=module>go()</SCRIPT>"))
        XCTAssertTrue(HTMLWidgetStops.needsScript("<button onclick=\"TelegramWidget.request('ask:More')\">More</button>"))
        XCTAssertTrue(HTMLWidgetStops.needsScript("<img\nONLOAD = go()>"))
    }

    func testOnlyTheEngineServiceEndingRestartsAWidget() {
        XCTAssertTrue(made().isEngineLoss("the widget engine process ended"))
        XCTAssertTrue(made().isEngineLoss(tooManyOps))
        XCTAssertTrue(made().isEngineLoss(tooMuchMainTime))
        XCTAssertFalse(made().isEngineLoss("Paint limit exceeded: 17 boxes with shadows, filters or transparency (max 16)"))
        XCTAssertFalse(made().isEngineLoss("the widget engine service is not sandboxed"))
        XCTAssertFalse(made().isEngineLoss(nil))
    }

    func testEngineRestartsAreCappedInAWindow() {
        let now: TimeInterval = 1000
        var fresh = made()
        XCTAssertTrue(fresh.restart(at: now))
        XCTAssertEqual(fresh.restartCount, 1)
        var twice = made(restarts: [now - 10, now - 5])
        XCTAssertTrue(twice.restart(at: now))
        XCTAssertEqual(twice.restartCount, 3)
        var full = made(restarts: [now - 30, now - 10, now - 5])
        XCTAssertFalse(full.restart(at: now))
        XCTAssertEqual(full.restartCount, 3, "a refused restart is not counted")
        XCTAssertFalse(full.restart(at: now + 29.9))
        XCTAssertTrue(full.restart(at: now + 30), "the oldest restart leaves the window after a minute")
        XCTAssertEqual(full.restartCount, 3)
        var old = made(restarts: [now - 200, now - 100, now - 61])
        XCTAssertTrue(old.restart(at: now), "old restarts leave the window")
        XCTAssertEqual(old.restartCount, 1)
    }

    func testServiceStopsNeverCountAsTheWidgetsOwnCrash() {
        let exhausted: [TimeInterval] = [970, 990, 995]
        XCTAssertEqual(step(HTMLWidgetStops.engineProcessEnded), .restart)
        XCTAssertEqual(step(HTMLWidgetStops.engineProcessEnded, restarts: exhausted), .suspend, "another widget's engine crash is not this widget's")
        XCTAssertEqual(step("the widget engine restart budget was exceeded"), .suspend)
        XCTAssertEqual(step("the widget content is quarantined", restarts: exhausted), .suspend)
        XCTAssertEqual(step(tooMuchMainTime), .restart)
        XCTAssertEqual(step(tooMuchMainTime, restarts: exhausted), .crash)
        XCTAssertEqual(step("the widget engine callback budget was exceeded"), .crash)
        XCTAssertEqual(step("CPU limit exceeded: more than 2000 ms of scripts in one task (inline-script-6.js)"), .crash)
        XCTAssertEqual(step(nil), .crash)
    }

    func testRepeatedStopsUseUpTheRestarts() {
        var recovery = made()
        for count in 1...3 {
            XCTAssertEqual(recovery.step(after: HTMLWidgetStops.engineProcessEnded, restarting: false, at: 1000 + Double(count)), .restart)
            XCTAssertEqual(recovery.restartCount, count)
        }
        XCTAssertEqual(recovery.step(after: tooManyOps, restarting: true, at: 1004), .wait)
        XCTAssertEqual(recovery.step(after: tooManyOps, restarting: false, at: 1004), .crash)
        XCTAssertEqual(recovery.step(after: HTMLWidgetStops.engineProcessEnded, restarting: false, at: 1004), .suspend)
        XCTAssertEqual(recovery.restartCount, 3)
        XCTAssertEqual(recovery.suspend(start: 1), 1)
        XCTAssertEqual(recovery.suspend(start: 1), 2)
        recovery.resume()
        XCTAssertEqual(recovery.step(after: tooManyOps, restarting: false, at: 1005), .restart)
        XCTAssertEqual(recovery.restartCount, 1)
    }

    func testAWidgetThatIsAlreadyRestartingWaitsForIt() {
        var recovery = made()
        XCTAssertEqual(recovery.step(after: HTMLWidgetStops.engineProcessEnded, restarting: true, at: 1000), .wait)
        XCTAssertEqual(recovery.step(after: tooManyOps, restarting: true, at: 1000), .wait)
        XCTAssertEqual(recovery.restartCount, 0)
        XCTAssertEqual(recovery.step(after: HTMLWidgetStops.engineContentQuarantined, restarting: true, at: 1000), .suspend)
        XCTAssertEqual(recovery.step(after: "a script failed", restarting: true, at: 1000), .crash)
        XCTAssertEqual(recovery.restartCount, 0)
    }

    func testASuspendedBubbleWaitsLongerEachTimeAndStartsAFreshWindow() {
        var recovery = made(restarts: [1, 2, 3])
        XCTAssertFalse(recovery.isSuspended)
        XCTAssertEqual(recovery.suspend(start: 10), 10)
        XCTAssertTrue(recovery.isSuspended)
        XCTAssertFalse(recovery.restart(at: 4))
        recovery.resume()
        XCTAssertFalse(recovery.isSuspended)
        XCTAssertEqual(recovery.restartCount, 0)
        XCTAssertTrue(recovery.restart(at: 4))
        XCTAssertEqual([1, 2, 3, 4, 5, 6].map { _ in recovery.suspend(start: 10) }, [20, 40, 80, 160, 300, 300])
    }

    func testTheServicePauseDoublesAndStartsOverAfterAQuietTime() {
        var pause = HTMLServicePause()
        XCTAssertFalse(pause.isActive(at: 0))
        pause.trip(at: 100)
        XCTAssertEqual(pause.length, 10)
        XCTAssertTrue(pause.isActive(at: 109.9))
        XCTAssertFalse(pause.isActive(at: 110))
        pause.trip(at: 105)
        XCTAssertEqual(pause.length, 20)
        XCTAssertTrue(pause.isActive(at: 124.9))
        XCTAssertFalse(pause.isActive(at: 125))
        for _ in 0..<10 {
            pause.trip(at: 200)
        }
        XCTAssertEqual(pause.length, 300)
        pause.trip(at: 800)
        XCTAssertEqual(pause.length, 300, "ten minutes are not longer than the quiet time")
        pause.trip(at: 1400.5)
        XCTAssertEqual(pause.length, 10)
        XCTAssertTrue(pause.isActive(at: 1410))
        XCTAssertFalse(pause.isActive(at: 1411))
    }

    func testAWidgetStopsAfterTwoCrashesOfItsOwn() {
        let crashes = HTMLWidgetCrashes()
        XCTAssertFalse(crashes.reachedLimit("chess"))
        XCTAssertEqual(crashes.record("chess"), 1)
        XCTAssertFalse(crashes.reachedLimit("chess"))
        XCTAssertEqual(crashes.record("clock"), 1)
        XCTAssertEqual(crashes.record("chess"), 2)
        XCTAssertTrue(crashes.reachedLimit("chess"))
        XCTAssertFalse(crashes.reachedLimit("clock"))
        XCTAssertEqual(crashes.record("chess"), 3)
        XCTAssertTrue(crashes.reachedLimit("chess"))
        crashes.reset("chess")
        XCTAssertFalse(crashes.reachedLimit("chess"))
        XCTAssertEqual(crashes.record("chess"), 1)
        XCTAssertEqual(crashes.record("clock"), 2)
    }

    func testCrashesFromManyThreadsAreAllCounted() {
        let crashes = HTMLWidgetCrashes()
        DispatchQueue.concurrentPerform(iterations: 400) { index in
            _ = crashes.record("chess")
            crashes.reset("clock \(index)")
        }
        XCTAssertEqual(crashes.record("chess"), 401)
    }
}
