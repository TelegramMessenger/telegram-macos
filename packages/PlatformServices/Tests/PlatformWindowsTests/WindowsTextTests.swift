@testable import PlatformWindows
import XCTest

final class WindowsTextTests: XCTestCase {
    func testTextSanitizationStripsControlsIncludingCombiningMarksAndCapsLength() {
        XCTAssertEqual(WindowsText.sanitize("An\0\u{0301}na \r\n Smith\u{0007}\u{0085}"), "An\u{0301}na Smith")
        XCTAssertEqual(WindowsText.sanitize("Con\0tact"), "Contact")
        let long = String(repeating: "ж", count: WindowsText.maxUTF8Bytes)
        XCTAssertEqual(WindowsText.sanitize(long), String(repeating: "ж", count: WindowsText.maxUTF8Bytes / 2))
    }
}
