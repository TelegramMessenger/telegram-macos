import XCTest
@testable import AgentAccessibility

final class AXAgentSafetyTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        EnglishCatalog.install()
    }

    private func verdict(_ role: String, _ label: String?, action: AXAgentAction = .press, classes: [String] = [], screen: [String] = [], value: String? = nil, name: String? = nil) -> AXAgentVerdict.Level {
        return AXAgentSafety.classify(AXAgentElementInfo(role: role, label: label, value: value, classes: classes, screen: screen), action: action, actionName: name).level
    }

    func testPaymentAndAccountControlsAreDenied() {
        XCTAssertEqual(verdict("button", "Buy Stars"), .deny)
        XCTAssertEqual(verdict("row", "Log Out"), .deny)
        XCTAssertEqual(verdict("button", "Выйти"), .deny)
        XCTAssertEqual(verdict("button", "Terminate Session"), .deny)
        XCTAssertEqual(verdict("button", "Mute", action: .action, name: "Send a Gift"), .deny)
    }

    func testSendDeleteLeaveBlockReportAskTheUser() {
        XCTAssertEqual(verdict("button", "Delete Chat"), .confirm)
        XCTAssertEqual(verdict("button", "Delete"), .confirm)
        XCTAssertEqual(verdict("button", "Send"), .confirm)
        XCTAssertEqual(verdict("button", "Leave Group"), .confirm)
        XCTAssertEqual(verdict("button", "Block User"), .confirm)
        XCTAssertEqual(verdict("menu_item", "Report"), .confirm)
        XCTAssertEqual(verdict("button", "Отправить"), .confirm)
        XCTAssertEqual(verdict("button", "Удалить чат"), .confirm)
        XCTAssertEqual(verdict("button", "Eliminar chat"), .confirm)
        XCTAssertEqual(verdict("button", "删除"), .confirm)
        XCTAssertEqual(verdict("row", "Delete"), .confirm)
        XCTAssertEqual(verdict("button", "Mute", action: .action, name: "Delete for everyone"), .confirm)
        XCTAssertEqual(verdict("button", "Delete", classes: ["AlertsUI.AlertView"]), .deny)
    }

    func testWordsMatchWholeWordsOnly() {
        XCTAssertEqual(verdict("button", "Sender info"), .confirm)
        XCTAssertEqual(verdict("button", "Payload"), .confirm)
        XCTAssertEqual(verdict("button", "Clearance"), .confirm)
    }

    func testLongRowLabelsWithMessagePreviewsStayOpenable() {
        XCTAssertEqual(verdict("row", "Alice, unread, last message: please send me the report today"), .allow)
    }

    func testListItemsNamedLikeDeniedWordsStayOpenable() {
        let chat = AXAgentElementInfo(role: "button", label: "gifts", value: "Outgoing Message Read GIF", listItem: true)
        XCTAssertEqual(AXAgentSafety.classify(chat, action: .press).level, .allow)
        XCTAssertEqual(AXAgentSafety.classify(chat, action: .action, actionName: "Delete").level, .deny)
        let swipe = AXAgentElementInfo(role: "button", label: "Delete", listItem: false)
        XCTAssertEqual(AXAgentSafety.classify(swipe, action: .press).level, .confirm)
        let lone = AXAgentElementInfo(role: "button", label: "gifts")
        XCTAssertEqual(AXAgentSafety.classify(lone, action: .press).level, .deny)
    }

    func testSafeNavigationIsAllowed() {
        XCTAssertEqual(verdict("tab", "Chats"), .allow)
        XCTAssertEqual(verdict("disclosure", "Advanced"), .allow)
        XCTAssertEqual(verdict("button", "Back"), .allow)
        XCTAssertEqual(verdict("button", "Назад"), .allow)
        XCTAssertEqual(verdict("row", "Notifications and Sounds"), .allow)
        XCTAssertEqual(verdict("list", nil, action: .scroll), .allow)
        XCTAssertEqual(verdict("text_field", "Message", action: .focus), .allow)
        XCTAssertEqual(verdict("search_field", "Search", action: .setValue), .allow)
        XCTAssertEqual(verdict("text_field", "Search chats", action: .setValue), .allow)
    }

    func testOtherActionsAsk() {
        XCTAssertEqual(verdict("button", "Mute"), .confirm)
        XCTAssertEqual(verdict("switch", "Show previews"), .confirm)
        XCTAssertEqual(verdict("button", nil), .confirm)
        XCTAssertEqual(verdict("text_field", "Bio", action: .setValue), .confirm)
        XCTAssertEqual(verdict("button", "Mute", action: .action, name: "Pin"), .confirm)
    }

    func testProtectedScreensAreDeniedByModuleAndClassName() {
        XCTAssertEqual(verdict("button", "Mute", screen: ["WalletUI.WalletController"]), .deny)
        XCTAssertEqual(verdict("tab", "Chats", classes: ["SettingsUI.TwoStepVerificationPasswordView"]), .deny)
        XCTAssertEqual(verdict("button", "Continue", classes: ["PaymentsUI.CheckoutView"]), .deny)
        XCTAssertEqual(verdict("button", "Next", screen: ["SettingsUI.PasscodeSettingsController"]), .deny)
        XCTAssertEqual(verdict("button", "Mute", classes: ["ChatUI.ChatAuthorView"]), .confirm)
        XCTAssertEqual(verdict("button", "Mute", classes: ["TGUIKit.ImageButton"]), .confirm)
    }

    func testAgentSurfacesAreNeverOperated() {
        XCTAssertEqual(verdict("button", "Allow", classes: ["AIAssistantUI.AIAssistantApprovalView"]), .deny)
        XCTAssertEqual(verdict("tab", "Chats", screen: ["AIAssistantUI.AIAssistantSettingsController"]), .deny)
    }

    func testAlertsOnlyAllowCancel() {
        XCTAssertEqual(verdict("button", "Cancel", classes: ["AlertsUI.AlertView"]), .allow)
        XCTAssertEqual(verdict("button", "OK", classes: ["AlertsUI.AlertView"]), .deny)
        XCTAssertEqual(verdict("button", "Allow", classes: ["TGUIKit.AlertController"]), .deny)
    }

    func testPrivacyEverybodyIsDenied() {
        XCTAssertEqual(verdict("radio", "Everybody", screen: ["SettingsUI.PrivacyController"]), .deny)
        XCTAssertEqual(verdict("radio", "Все", screen: ["SettingsUI.SelectivePrivacyController"]), .deny)
        XCTAssertEqual(verdict("tab", "Все", screen: ["ChatListUI.ChatListController"]), .allow)
    }

    func testSecureFieldsAreUnreadable() {
        let info = AXAgentElementInfo(role: "secure_field", label: "Password")
        XCTAssertFalse(AXAgentSafety.canRead(info))
        XCTAssertEqual(AXAgentSafety.classify(info, action: .setValue).level, .deny)
        XCTAssertEqual(AXAgentSafety.classify(info, action: .focus).level, .deny)
    }

    func testClassTokens() {
        XCTAssertEqual(AXAgentSafety.tokens(ofClass: "SettingsUI.TwoStepVerificationController"), ["two", "step", "verification", "controller"])
        XCTAssertEqual(AXAgentSafety.tokens(ofClass: "TGUIKit.NSButtonView"), ["ns", "button", "view"])
        XCTAssertEqual(AXAgentSafety.tokens(ofClass: "InputDataController<Foo>"), ["input", "data", "controller"])
    }

    func testExtraLocalizedWords() {
        let info = AXAgentElementInfo(role: "button", label: "Sendir")
        XCTAssertEqual(AXAgentSafety.classify(info, action: .press).level, .confirm)
        XCTAssertEqual(AXAgentSafety.classify(info, action: .press, extraWords: ["sendir"]).level, .deny)
    }

    func testRateLimiter() {
        let limiter = AXAgentRateLimiter(limit: 3, window: 60, failureLimit: 2, cooldown: 30)
        XCTAssertNil(limiter.admit(now: 0))
        XCTAssertNil(limiter.admit(now: 1))
        XCTAssertNil(limiter.admit(now: 2))
        XCTAssertNotNil(limiter.admit(now: 3))
        XCTAssertNil(limiter.admit(now: 61))
        limiter.record(success: false, now: 62)
        limiter.record(success: false, now: 62)
        XCTAssertNotNil(limiter.admit(now: 70))
        XCTAssertNil(limiter.admit(now: 200))
    }
}
