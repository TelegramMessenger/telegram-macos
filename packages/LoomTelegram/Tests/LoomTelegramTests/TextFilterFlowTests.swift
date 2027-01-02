import LoomCore
import XCTest

final class TextFilterFlowTests: XCTestCase {
    func testAllowMatchesEveryInsertedCharacterAndAlwaysAllowsDeleting() {
        XCTAssertTrue(LoomTextFilter.allows("[0-9.,]", "12.5"))
        XCTAssertTrue(LoomTextFilter.allows("[0-9.,]", ","))
        XCTAssertTrue(LoomTextFilter.allows("[0-9.,]", ""))
        XCTAssertFalse(LoomTextFilter.allows("[0-9.,]", "1a"))
        XCTAssertFalse(LoomTextFilter.allows("[0-9.,]", "12 TON"))
        XCTAssertFalse(LoomTextFilter.allows("[0-9]", "1\n2"))
        XCTAssertTrue(LoomTextFilter.allows("", "anything"))
        XCTAssertTrue(LoomTextFilter.allows("[", "an invalid pattern filters nothing"))
        XCTAssertTrue(LoomTextFilter.allows("ab|c", "abcab"))
        XCTAssertFalse(LoomTextFilter.allows("ab|c", "abb"))
    }

    func testTheCacheStaysBoundedAndCorrect() {
        for i in 0..<100 {
            XCTAssertTrue(LoomTextFilter.allows("[\(i % 10)]", "\(i % 10)\(i % 10)"))
            XCTAssertFalse(LoomTextFilter.allows("[\(i % 10)]", "x"))
        }
    }
}
