import XCTest
@testable import ChatListRules

final class ChatListKeyboardSelectionTests: XCTestCase {
    private let rows = ["a", "b", "c", "d"]

    func testTargetsOfAnArrowKey() {
        let cases: [(String?, Int, Bool, [String])] = [
            ("b", 1, true, ["c", "d", "a"]), ("d", 1, true, ["a", "b", "c"]), (nil, 1, true, rows),
            ("c", -1, true, ["b", "a"]), ("a", -1, true, []), (nil, -1, true, []),
            ("d", 1, false, []), ("a", -1, false, []), (nil, -1, false, ["d", "c", "b", "a"]), ("gone", 1, false, rows),
        ]
        for (sel, dir, wraps, expected) in cases {
            XCTAssertEqual(ChatListKeyboardSelection.target(rows: rows, selected: sel, direction: dir, wraps: wraps), expected)
        }
        XCTAssertEqual(ChatListKeyboardSelection.target(rows: [], selected: nil, direction: 1, wraps: true), [])
        XCTAssertEqual(ChatListKeyboardSelection.target(rows: rows, selected: "a", direction: 0, wraps: true), [])
        XCTAssertEqual(ChatListKeyboardSelection.target(rows: ["a"], selected: "a", direction: 1, wraps: true), [])
    }
}
