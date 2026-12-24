import XCTest
@testable import InputView
@testable import ChatInputText

final class ComposerDraftEqualityTests: XCTestCase {
    func testEquivalentSpellingsDoNotShareUTF16Offsets() {
        for (first, second) in [("éZ", "e\u{301}Z"), ("éze\u{301}", "e\u{301}zé")] {
            XCTAssertEqual(first, second)
            let a = ChatTextInputState(inputText: first, selectionRange: 0 ..< 0, attributes: [])
            let b = ChatTextInputState(inputText: second, selectionRange: 0 ..< 0, attributes: [])
            XCTAssertNotEqual(a, b)
            XCTAssertNotEqual(a.textInputState(), b.textInputState())
            XCTAssertEqual(a.textInputState(), a.textInputState())
        }
    }
}
