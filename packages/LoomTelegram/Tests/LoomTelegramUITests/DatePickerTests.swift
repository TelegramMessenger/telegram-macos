import XCTest
@testable import LoomCore
@testable import LoomUI
import LoomTelegram

final class DatePickerTests: WindowTestCase {
    func testDatePickerIsAGlassPillThatTapsOnMouseDown() throws {
        let v = try drawnTestView("""
        state taps = 0
        VStack(spacing: 0, alignment: .leading) { DatePicker(title: "Today", width: 135, label: "Date").onTap { taps += 1 }.id("day") Spacer() }
        """, 300, 100)
        let e = try XCTUnwrap(v.element(withId: "day"))
        XCTAssertEqual(e.frame.size, CGSize(width: 135, height: 30))
        XCTAssertEqual(LoomSurfaceValues.field(e.style.backdrop, "material")?.text, "glass")
        XCTAssertTrue(e.style.tapOnPress)
        XCTAssertTrue(v.pageTakesClick(at: CGPoint(x: e.frame.midX, y: e.frame.midY)))
        mountWindow(v)
        let down = try XCTUnwrap(mouse(.leftMouseDown, location: CGPoint(x: 60, y: v.bounds.height - 15), windowNumber: windows.last!.windowNumber))
        v.mouseDown(with: down)
        v.updateNow()
        XCTAssertEqual(v.runtime.value(of: "taps"), .int(1))
        closeTestWindows(detach: true)
    }
}
