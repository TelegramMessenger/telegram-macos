import XCTest
@testable import ChatMessageRules

final class ReadTimeSliceTests: XCTestCase {
    func testSliceSplitsAtTheEndOfActivity() {
        let slice = ReadTimeSlice.between(10, 40, activeUntil: 25)
        XCTAssertEqual(slice, ReadTimeSlice(totalMs: 30000, activeMs: 15000))
        XCTAssertEqual(ReadTimeSlice.between(10, 20, activeUntil: 5), ReadTimeSlice(totalMs: 10000, activeMs: 0))
        XCTAssertEqual(ReadTimeSlice.between(10, 20, activeUntil: 50), ReadTimeSlice(totalMs: 10000, activeMs: 10000))
    }
}
