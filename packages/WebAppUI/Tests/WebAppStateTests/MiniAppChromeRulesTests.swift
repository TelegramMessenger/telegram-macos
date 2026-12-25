import Foundation
import XCTest
@testable import WebAppState

final class MiniAppChromeRulesTests: XCTestCase {
    private func hexColor(_ text: String) -> String? {
        guard text.hasPrefix("#"), text.count == 7, text.dropFirst().allSatisfy({ $0.isHexDigit }) else { return nil }
        return text.lowercased()
    }

    func testInvalidHeaderColorDoesNotWipeExistingHeaderColorOrKey() {
        var state = WebpageModalState()
        XCTAssertTrue(MiniAppChromeRules.applyHeaderColor(["color": "#2481CC"], to: &state, parseColor: hexColor))
        XCTAssertEqual(state.headerColor, "#2481cc")
        XCTAssertFalse(MiniAppChromeRules.applyHeaderColor(["color": "bad"], to: &state, parseColor: hexColor))
        XCTAssertEqual(state.headerColor, "#2481cc")

        XCTAssertTrue(MiniAppChromeRules.applyHeaderColor(["color_key": "secondary_bg_color"], to: &state, parseColor: hexColor))
        XCTAssertNil(state.headerColor)
        XCTAssertEqual(state.headerColorKey, "secondary_bg_color")
        XCTAssertFalse(MiniAppChromeRules.applyHeaderColor(["color": ""], to: &state, parseColor: hexColor))
        XCTAssertFalse(MiniAppChromeRules.applyHeaderColor(["color_key": "unknown"], to: &state, parseColor: hexColor))
        XCTAssertEqual(state.headerColorKey, "secondary_bg_color")
    }

    func testBottomButtonRespectsIsActiveAndHidesBlankText() {
        var state = WebpageModalState()
        XCTAssertTrue(MiniAppChromeRules.applyBottomButton(.main, payload: ["is_visible": true, "is_active": false, "text": "Pay", "color": "#2481CC", "position": "left"], to: &state, parseColor: hexColor))
        XCTAssertEqual(state.main?.isVisible, true)
        XCTAssertEqual(state.main?.isActive, false)
        XCTAssertNil(state.main?.position)
        XCTAssertEqual(MiniAppChromeRules.visibleButtonText(state.main), "Pay")
        XCTAssertFalse(MiniAppChromeRules.canPress(state.main))

        XCTAssertTrue(MiniAppChromeRules.applyBottomButton(.main, payload: ["is_visible": true, "text": "Pay"], to: &state, parseColor: hexColor))
        XCTAssertTrue(MiniAppChromeRules.canPress(state.main))

        XCTAssertTrue(MiniAppChromeRules.applyBottomButton(.secondary, payload: ["is_visible": true, "text": "   \n ", "position": "top"], to: &state, parseColor: hexColor))
        XCTAssertEqual(state.secondary?.isVisible, false)
        XCTAssertEqual(state.secondary?.position, .top)
        XCTAssertNil(MiniAppChromeRules.visibleButtonText(state.secondary))
        XCTAssertFalse(MiniAppChromeRules.canPress(state.secondary))
        XCTAssertFalse(MiniAppChromeRules.applyBottomButton(.main, payload: ["is_visible": NSNumber(value: 1)], to: &state, parseColor: hexColor))
    }

    func testBackButtonClosingBehaviorAndColors() {
        XCTAssertNil(MiniAppChromeRules.nextBackButton(["is_visible": false], current: false))
        XCTAssertNil(MiniAppChromeRules.nextBackButton(["is_visible": NSNumber(value: 1)], current: false))
        XCTAssertEqual(MiniAppChromeRules.nextBackButton(["is_visible": true], current: false), true)

        var state = WebpageModalState()
        XCTAssertTrue(MiniAppChromeRules.applyClosingBehavior(["need_confirmation": true], to: &state))
        XCTAssertFalse(MiniAppChromeRules.applyClosingBehavior([:], to: &state))
        XCTAssertFalse(MiniAppChromeRules.applyClosingBehavior(["need_confirmation": NSNumber(value: 0)], to: &state))
        XCTAssertTrue(state.needConfirmation)
        XCTAssertTrue(MiniAppChromeRules.applyClosingBehavior(["need_confirmation": false], to: &state))
        XCTAssertFalse(state.needConfirmation)

        XCTAssertTrue(MiniAppChromeRules.applyBackgroundColor(["color": "#112233"], to: &state, parseColor: hexColor))
        XCTAssertFalse(MiniAppChromeRules.applyBackgroundColor(["color": "bad"], to: &state, parseColor: hexColor))
        XCTAssertEqual(state.backgroundColor, "#112233")
        XCTAssertTrue(MiniAppChromeRules.applyBottomBarColor(["color": "#445566"], to: &state, parseColor: hexColor))
        XCTAssertEqual(state.bottomBarColor, "#445566")
        XCTAssertTrue(MiniAppChromeRules.applySettingsButton(["is_visible": true], to: &state))
        XCTAssertTrue(state.hasSettings)
    }
}
