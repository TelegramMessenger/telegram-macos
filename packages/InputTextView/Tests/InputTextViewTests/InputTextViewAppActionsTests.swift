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
        super.tearDown()
    }

    func testInputTextViewAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(Window, String?, ChatTextInputState, AnalyticsContext, (ChatTextInputState) -> Void), Void>.inputTextViewShowTranslate.name, "inputTextView.showTranslate")
        AppActions.register(.inputTextViewShowTranslate) { _, _ in }
        XCTAssertTrue(AppActions.isRegistered(.inputTextViewShowTranslate))
    }
}
