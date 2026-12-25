import Foundation
import XCTest
@testable import WebAppUI

final class BrowserEmojiStatusActionTests: XCTestCase {
    private func parse(_ duration: Any) -> Result<BrowserEmojiStatusAction.Parameters, BrowserEmojiStatusAction.Failure> {
        return BrowserEmojiStatusAction.parse(["custom_emoji_id": "12345", "duration": duration], timestamp: 1000)
    }

    private func assertInvalidDuration(_ value: Any, file: StaticString = #filePath, line: UInt = #line) {
        switch parse(value) {
        case .success:
            XCTFail("expected invalidDuration", file: file, line: line)
        case let .failure(error):
            XCTAssertEqual(error, .invalidDuration, file: file, line: line)
        }
    }

    private func assertDuration(_ value: Any, equals expected: Int32?, file: StaticString = #filePath, line: UInt = #line) {
        switch parse(value) {
        case let .success(parameters):
            XCTAssertEqual(parameters.fileId, 12345, file: file, line: line)
            XCTAssertEqual(parameters.duration, expected, file: file, line: line)
        case let .failure(error):
            XCTFail("unexpected failure \(error)", file: file, line: line)
        }
    }

    func testParseRejectsBooleanNegativeAndOverflowingDurations() {
        assertInvalidDuration(true)
        assertInvalidDuration(false)
        assertInvalidDuration(NSNumber(value: true))
        assertInvalidDuration(NSNumber(value: false))
        assertInvalidDuration(-1)
        assertInvalidDuration(Int64(Int32.max) + 1)
        assertInvalidDuration(Int64.max)
    }

    func testParseAcceptsNumericAndStringDurations() {
        assertDuration(NSNull(), equals: nil)
        assertDuration(NSNumber(value: 0), equals: nil)
        assertDuration(NSNumber(value: 1), equals: 1)
        assertDuration(NSNumber(value: 3600), equals: 3600)
        assertDuration(Int(60), equals: 60)
        assertDuration("120", equals: 120)
    }
}
