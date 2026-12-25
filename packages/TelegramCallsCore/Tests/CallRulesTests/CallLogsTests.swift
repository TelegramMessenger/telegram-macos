import Foundation
import XCTest
@testable import CallRules

final class CallLogsCleanupTests: XCTestCase {
    private func file(_ name: String, _ age: TimeInterval) -> (URL, Date) {
        return (URL(fileURLWithPath: "/tmp/calls/\(name)"), Date(timeIntervalSince1970: 1_000_000 - age))
    }

    func testNothingRemovedAtOrBelowLimit() {
        XCTAssertEqual(callLogsToRemove([], limit: 20), [])
        let files = (0 ..< 20).map { file("\($0)", TimeInterval($0)) }
        XCTAssertEqual(callLogsToRemove(files, limit: 20), [])
    }

    func testRemovesOldestAboveLimit() {
        let files = [file("new", 1), file("oldest", 100), file("mid", 50), file("older", 70)]
        XCTAssertEqual(callLogsToRemove(files, limit: 2).map { $0.lastPathComponent }, ["oldest", "older"])
    }

    func testRemovesEverythingAboveLimitAtOnce() {
        let files = (0 ..< 45).map { file("\($0)", TimeInterval($0)) }
        let removed = callLogsToRemove(files, limit: 20)
        XCTAssertEqual(removed.count, 25)
        XCTAssertEqual(Set(removed.map { $0.lastPathComponent }), Set((20 ..< 45).map { "\($0)" }))
    }

    func testZeroLimitRemovesAll() {
        let files = [file("a", 1), file("b", 2)]
        XCTAssertEqual(Set(callLogsToRemove(files, limit: 0).map { $0.lastPathComponent }), ["a", "b"])
    }
}
