import Cocoa
import XCTest
import AppAnalytics
import InputView
import TGUIKit
import TelegramContext
import TelegramCore
@testable import InputTextView

private final class TestInlineAvatarLayer: SimpleLayer, InputInlineAvatarLayer {}

final class InputTextViewAppActionsTests: XCTestCase {
    override func tearDown() {
        AppActions.unregister(.inputTextViewShowDateSelector)
        AppActions.unregister(.inputTextViewShowPremiumBoarding)
        AppActions.unregister(.inputTextViewShowTranslate)
        AppActions.unregister(.inputTextViewMakeInlineAvatarLayer)
        AppActions.unregister(.inputTextViewMakeEmojiPicker)
        super.tearDown()
    }

    func testInputTextViewAppActionsRegisterByTypedKey() {
        XCTAssertEqual(AppAction<(Window, Date, (Date) -> Void), Void>.inputTextViewShowDateSelector.name, "inputTextView.showDateSelector")
        XCTAssertEqual(AppAction<(Window, AnalyticsContext), Void>.inputTextViewShowPremiumBoarding.name, "inputTextView.showPremiumBoarding")
        XCTAssertEqual(AppAction<(Window, String?, ChatTextInputState, AnalyticsContext, (NSAttributedString) -> Void), Void>.inputTextViewShowTranslate.name, "inputTextView.showTranslate")
        XCTAssertEqual(AppAction<(NSRect, EnginePeer), any InputInlineAvatarLayer>.inputTextViewMakeInlineAvatarLayer.name, "inputTextView.makeInlineAvatarLayer")
        XCTAssertEqual(AppAction<((NSAttributedString) -> Void), ViewController?>.inputTextViewMakeEmojiPicker.name, "inputTextView.makeEmojiPicker")
        AppActions.register(.inputTextViewShowDateSelector) { _, _ in }
        AppActions.register(.inputTextViewShowPremiumBoarding) { _, _ in }
        AppActions.register(.inputTextViewShowTranslate) { _, _ in }
        AppActions.register(.inputTextViewMakeInlineAvatarLayer) { _, _ in TestInlineAvatarLayer() }
        AppActions.register(.inputTextViewMakeEmojiPicker) { _, _ in nil }
        XCTAssertTrue(AppActions.isRegistered(.inputTextViewShowDateSelector))
        XCTAssertTrue(AppActions.isRegistered(.inputTextViewShowPremiumBoarding))
        XCTAssertTrue(AppActions.isRegistered(.inputTextViewShowTranslate))
        XCTAssertTrue(AppActions.isRegistered(.inputTextViewMakeInlineAvatarLayer))
        XCTAssertTrue(AppActions.isRegistered(.inputTextViewMakeEmojiPicker))
    }
}
