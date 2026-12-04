import AppKit
import XCTest
@testable import ChatUI

final class ChatServiceClockIconsTests: XCTestCase {
    func testClockImagesAreCachedPerColour() {
        let first = ChatServiceClockIcons.icons(.white)
        let again = ChatServiceClockIcons.icons(.white)
        XCTAssertTrue(first.face === again.face)
        XCTAssertTrue(first.hour === again.hour)
        XCTAssertTrue(first.minute === again.minute)
        let other = ChatServiceClockIcons.icons(.red)
        XCTAssertFalse(first.face === other.face)
    }
}
