import XCTest
import AppKit
@testable import TGUIKit
@testable import LoomNative

final class TimePickerAccessibilityTests: XCTestCase {
    override func setUp() {
        super.setUp()
        TGUIKitTestBootstrap.install()
        TGUIKitAccessibility.isEnabled = true
    }

    private func fields(_ picker: TimePicker) -> [NSView] {
        return (picker.accessibilityChildren() ?? []).compactMap { $0 as? NSView }
    }

    func testPickerIsATimeGroupWithOneFieldPerUnit() {
        let picker = TimePicker(selected: TimePickerOption(hours: 9, minutes: 5))
        XCTAssertEqual(picker.accessibilityRole(), .group)
        XCTAssertEqual(picker.accessibilityLabel(), "Time")
        XCTAssertEqual(picker.accessibilityValue() as? String, "09:05")
        let children = fields(picker)
        XCTAssertEqual(children.map { $0.accessibilityLabel() }, ["Hours", "Minutes"])
        XCTAssertTrue(children.allSatisfy { $0.accessibilityRole() == .incrementor })
        XCTAssertEqual(children.map { $0.accessibilityValue() as? String }, ["9", "5"])

        let withSeconds = TimePicker(selected: TimePickerOption(hours: 1, minutes: 2, seconds: 3))
        XCTAssertEqual(fields(withSeconds).map { $0.accessibilityLabel() }, ["Hours", "Minutes", "Seconds"])
        XCTAssertEqual(withSeconds.accessibilityValue() as? String, "01:02:03")
    }

    func testPickerTakesTheNameOfItsCaption() {
        let picker = TimePicker(selected: TimePickerOption(hours: 9, minutes: 0))
        picker.setAccessibilityLabel("Opening Time")
        XCTAssertEqual(picker.accessibilityLabel(), "Opening Time")
    }

    func testIncrementAndDecrementWrapAndUpdateTheSelection() {
        let picker = TimePicker(selected: TimePickerOption(hours: 23, minutes: 0))
        let children = fields(picker)
        XCTAssertTrue(children[0].accessibilityPerformIncrement())
        XCTAssertEqual(picker.selected.hours, 0)
        XCTAssertTrue(children[1].accessibilityPerformDecrement())
        XCTAssertEqual(picker.selected.minutes, 59)
        XCTAssertEqual(picker.accessibilityValue() as? String, "00:59")
    }

    func testRejectedValuesKeepTheSelection() {
        let picker = TimePicker(selected: TimePickerOption(hours: 10, minutes: 30))
        picker.update = { option in option.hours < 11 }
        XCTAssertTrue(fields(picker)[0].accessibilityPerformIncrement())
        XCTAssertEqual(picker.selected.hours, 10)
        XCTAssertTrue(fields(picker)[0].accessibilityPerformDecrement())
        XCTAssertEqual(picker.selected.hours, 9)
    }
}
