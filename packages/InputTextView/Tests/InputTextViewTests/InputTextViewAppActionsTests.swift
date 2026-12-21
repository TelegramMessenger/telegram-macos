import Cocoa
import XCTest
import AppAnalytics
import InputView
import LoomAppKit; import Colors
import TelegramContext
import TelegramCore
@testable import InputTextView

final class InputTextViewAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.inputTextViewShowTranslate)
        AppActions.unregister(.inputTextViewMakeEmojiPicker)
        super.tearDown()
    }

    func testInputTextViewAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(Window, String?, ChatTextInputState, AnalyticsContext, (ChatTextInputState) -> Void), Void>.inputTextViewShowTranslate.name, "inputTextView.showTranslate")
        XCTAssertEqual(AppAction<((Updated_ChatTextInputState) -> Void), LoomScreenHost?>.inputTextViewMakeEmojiPicker.name, "inputTextView.makeEmojiPicker")
        AppActions.register(.inputTextViewShowTranslate) { _, _ in }
        AppActions.register(.inputTextViewMakeEmojiPicker) { _, _ in nil }
        XCTAssertTrue(AppActions.isRegistered(.inputTextViewShowTranslate))
        XCTAssertTrue(AppActions.isRegistered(.inputTextViewMakeEmojiPicker))
    }
}
