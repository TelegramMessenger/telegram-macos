import ChatMessageRules
import XCTest

final class ChatInterfaceInputContextTests: XCTestCase {
    func testBridgeWindowingAndSelectionLengthGuard() {
        for (text, selection) in [("x😀a", 3 ..< 4), ("😀word", 2 ..< 6), ("😀👍 ok", 2 ..< 7),
                                  ("😀" + String(repeating: "a", count: 1024), 2 ..< 1026), ("x😀", 1 ..< 4)] {
            XCTAssertNil(textInputContextQueryRangeAndType(in: text, selection: selection, includeContext: false), text)
        }

        let text = String(repeating: "中", count: 400) + "😀a"
        let result = textInputContextQueryRangeAndType(in: text, selection: 400 ..< 402, includeContext: false)
        XCTAssertEqual(result.map { String(text[$0.0]) }, "😀")
        XCTAssertEqual(result?.1, [.swapEmoji])
        XCTAssertNil(result?.2)

        let mention = textInputContextQueryRangeAndType(in: "@gif cats", selection: 9 ..< 9, includeContext: true)
        XCTAssertEqual(mention.map { String("@gif cats"[$0.0]) }, "gif")
        XCTAssertEqual(mention?.1, [.contextRequest])
        XCTAssertEqual(mention?.2.map { String("@gif cats"[$0]) }, "cats")
    }
}
