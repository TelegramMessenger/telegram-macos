import XCTest
@testable import DocumentServer

final class DocumentContactPhoneFormatterTests: XCTestCase {
    func testRepeatedContactPhonesDoNotReenterNativeFormatter() {
        var calls = 0
        let formatter = DocumentContactPhoneFormatter { source in calls += 1; return "+" + source }
        for _ in 0..<50 { XCTAssertEqual(formatter.format("14155552671")?.formatted, "+14155552671") }
        XCTAssertEqual(calls, 1)
    }

    func testInputAndOutputBoundsPrecedeCaching() {
        var calls = 0
        let formatter = DocumentContactPhoneFormatter { _ in calls += 1; return String(repeating: "x", count: 4097) }
        XCTAssertNil(formatter.format(String(repeating: "😀", count: 2049)))
        XCTAssertEqual(calls, 0)
        XCTAssertNil(formatter.format("1"))
        XCTAssertNil(formatter.format("1"))
        XCTAssertEqual(calls, 2)
    }

    func testCacheBoundsCountAndAggregateText() {
        var calls = 0
        let formatter = DocumentContactPhoneFormatter(capacity: 2, maximumUnits: 4) { source in calls += 1; return source }
        XCTAssertNotNil(formatter.format("1"))
        XCTAssertNotNil(formatter.format("2"))
        XCTAssertNotNil(formatter.format("1"))
        XCTAssertEqual(calls, 2)
        XCTAssertNotNil(formatter.format("3"))
        XCTAssertNotNil(formatter.format("2"))
        XCTAssertEqual(calls, 4)
        XCTAssertNotNil(formatter.format("12345"))
        XCTAssertNotNil(formatter.format("12345"))
        XCTAssertEqual(calls, 6)
    }
}
