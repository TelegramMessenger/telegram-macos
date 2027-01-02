import XCTest
@testable import HTMLBubblePolicy

final class HTMLWidgetStopsTests: XCTestCase {
    func testOnlyWidgetsWithScriptShowTheStoppedBadge() {
        XCTAssertFalse(HTMLWidgetStops.needsScript("<table><tr><td style=\"opacity:.6\">Mon</td><td>3</td></tr></table>"))
        XCTAssertFalse(HTMLWidgetStops.needsScript("<p>Scripts are described here, but none runs</p>"))
        XCTAssertFalse(HTMLWidgetStops.needsScript("<scripted-tag>text</scripted-tag><p once upon=1>"))
        XCTAssertTrue(HTMLWidgetStops.needsScript("<p id=p></p><script>p.textContent=1</script>"))
        XCTAssertTrue(HTMLWidgetStops.needsScript("<SCRIPT type=module>go()</SCRIPT>"))
        XCTAssertTrue(HTMLWidgetStops.needsScript("<button onclick=\"TelegramWidget.request('ask:More')\">More</button>"))
        XCTAssertTrue(HTMLWidgetStops.needsScript("<img\nONLOAD = go()>"))
    }
}
