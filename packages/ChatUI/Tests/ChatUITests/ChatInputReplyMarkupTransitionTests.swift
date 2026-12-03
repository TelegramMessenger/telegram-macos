import XCTest
@testable import ChatUI

final class ChatInputReplyMarkupTransitionTests: XCTestCase {
    private let bots = [["@dictatorgaybot"], ["@kqwekfwbot"]]
    private let toggle = [["Enable", "Disable"]]

    func testDifferentButtonsCrossFade() {
        XCTAssertTrue(ChatInputReplyMarkupTransition.replacesVisibleKeyboard(wasShown: true, isShown: true, previous: bots, next: toggle))
    }

    func testSameButtonsUpdateInPlace() {
        XCTAssertFalse(ChatInputReplyMarkupTransition.replacesVisibleKeyboard(wasShown: true, isShown: true, previous: bots, next: bots), "An edit, reaction or translation of the keyboard message must not blink the keyboard")
    }

    func testRenamedButtonCrossFades() {
        XCTAssertTrue(ChatInputReplyMarkupTransition.replacesVisibleKeyboard(wasShown: true, isShown: true, previous: bots, next: [["@dictatorgaybot"], ["@otherbot"]]))
    }

    func testHiddenKeyboardNeverCrossFades() {
        XCTAssertFalse(ChatInputReplyMarkupTransition.replacesVisibleKeyboard(wasShown: false, isShown: true, previous: bots, next: toggle))
        XCTAssertFalse(ChatInputReplyMarkupTransition.replacesVisibleKeyboard(wasShown: true, isShown: false, previous: bots, next: toggle))
    }

    func testFirstKeyboardNeverCrossFades() {
        XCTAssertFalse(ChatInputReplyMarkupTransition.replacesVisibleKeyboard(wasShown: true, isShown: true, previous: nil, next: toggle))
    }
}
