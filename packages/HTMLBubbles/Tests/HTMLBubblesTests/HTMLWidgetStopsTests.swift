import XCTest
@testable import HTMLBubbles
import WidgetSandbox

final class HTMLWidgetStopsTests: NovaTestCase {
    func testOnlyWidgetsWithScriptShowTheStoppedBadge() {
        XCTAssertFalse(HTMLWidgetStops.needsScript("<table><tr><td style=\"opacity:.6\">Mon</td><td>3</td></tr></table>"))
        XCTAssertFalse(HTMLWidgetStops.needsScript("<p>Scripts are described here, but none runs</p>"))
        XCTAssertTrue(HTMLWidgetStops.needsScript("<p id=p></p><script>p.textContent=1</script>"))
        XCTAssertTrue(HTMLWidgetStops.needsScript("<SCRIPT type=module>go()</SCRIPT>"))
        XCTAssertTrue(HTMLWidgetStops.needsScript("<button onclick=\"TelegramWidget.request('ask:More')\">More</button>"))
    }

    func testOnlyTheEngineServiceEndingRestartsAWidget() {
        XCTAssertTrue(HTMLWidgetStops.isEngineLoss("the widget engine process ended"))
        XCTAssertFalse(HTMLWidgetStops.isEngineLoss("Paint limit exceeded: 17 boxes with shadows, filters or transparency (max 16)"))
        XCTAssertFalse(HTMLWidgetStops.isEngineLoss("the widget engine service is not sandboxed"))
        XCTAssertFalse(HTMLWidgetStops.isEngineLoss(nil))
    }

    func testEngineRestartsAreCappedInAWindow() {
        let now: CFTimeInterval = 1000
        XCTAssertTrue(HTMLWidgetStops.allowsEngineRestart(after: [], now: now))
        XCTAssertTrue(HTMLWidgetStops.allowsEngineRestart(after: [now - 10, now - 5], now: now))
        XCTAssertFalse(HTMLWidgetStops.allowsEngineRestart(after: [now - 30, now - 10, now - 5], now: now))
        XCTAssertTrue(HTMLWidgetStops.allowsEngineRestart(after: [now - 200, now - 100, now - 61], now: now), "old restarts leave the window")
    }

    func testServiceStopsNeverCountAsTheWidgetsOwnCrash() {
        let now: CFTimeInterval = 1000
        let exhausted: [CFTimeInterval] = [now - 30, now - 10, now - 5]
        XCTAssertEqual(HTMLWidgetStops.outcome(of: HTMLWidgetStops.engineProcessEnded, restarts: [], now: now), .restart)
        XCTAssertEqual(HTMLWidgetStops.outcome(of: HTMLWidgetStops.engineProcessEnded, restarts: exhausted, now: now), .suspend, "another widget's engine crash is not this widget's")
        XCTAssertEqual(HTMLWidgetStops.outcome(of: "the widget engine restart budget was exceeded", restarts: [], now: now), .suspend)
        XCTAssertEqual(HTMLWidgetStops.outcome(of: "the widget content is quarantined", restarts: exhausted, now: now), .suspend)
        XCTAssertEqual(HTMLWidgetStops.outcome(of: WidgetHost.mainTimeReason, restarts: [], now: now), .restart)
        XCTAssertEqual(HTMLWidgetStops.outcome(of: WidgetHost.mainTimeReason, restarts: exhausted, now: now), .crash)
        XCTAssertEqual(HTMLWidgetStops.outcome(of: "the widget engine callback budget was exceeded", restarts: [], now: now), .crash)
        XCTAssertEqual(HTMLWidgetStops.outcome(of: "CPU limit exceeded: more than 2000 ms of scripts in one task (inline-script-6.js)", restarts: [], now: now), .crash)
    }
}
