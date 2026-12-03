import XCTest
@testable import LockdownMode
@testable import LocalAgent

final class LockdownAssistantRuleTests: LocalAgentTestCase {
    private func withDefaults(_ test: () -> Void) {
        let suite = "LockdownAssistantRuleTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let previousDefaults = LockdownMode.defaults
        LockdownMode.defaults = defaults
        defer {
            defaults.removePersistentDomain(forName: suite)
            LockdownMode.defaults = previousDefaults
        }
        test()
    }

    func testAssistantRuleControlsAccessAndIsInactiveWhenModeIsOff() {
        let suite = "LockdownAssistantRuleTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let previousDefaults = LockdownMode.defaults
        LockdownMode.defaults = defaults
        defer {
            defaults.removePersistentDomain(forName: suite)
            LockdownMode.defaults = previousDefaults
        }
        let permissions = LocalAgentPermissions(fullAccess: true)
        LockdownMode.isEnabled = true
        LockdownMode.setRule(.allow, for: .assistant)
        XCTAssertEqual(permissions.rule(for: "send_message"), .allow)
        LockdownMode.setRule(.ask, for: .assistant)
        XCTAssertEqual(permissions.rule(for: "read_messages"), .allow)
        XCTAssertEqual(permissions.rule(for: "send_message"), .confirm)
        XCTAssertEqual(permissions.rule(for: "ui_press"), .deny)
        LockdownMode.setRule(.never, for: .assistant)
        XCTAssertEqual(permissions.rule(for: "read_messages"), .deny)
        XCTAssertEqual(permissions.rule(for: "send_message"), .deny)
        XCTAssertTrue(permissions.isLockdownDenied("read_messages"))
        LockdownMode.isEnabled = false
        XCTAssertEqual(permissions.rule(for: "read_messages"), .allow)
        XCTAssertEqual(permissions.rule(for: "send_message"), .allow)
    }

    func testDestructiveRuleAppliesWhenAssistantHasFullAccess() {
        withDefaults {
            LockdownMode.isEnabled = true
            LockdownMode.setRule(.allow, for: .assistant)
            let permissions = LocalAgentPermissions(fullAccess: true, actions: ["delete_messages": .allow])
            LockdownMode.setRule(.never, for: .destructiveActions)
            XCTAssertEqual(permissions.rule(for: "delete_messages"), .deny)
            XCTAssertTrue(permissions.isLockdownDenied("delete_messages"))
            LockdownMode.setRule(.ask, for: .destructiveActions)
            XCTAssertEqual(permissions.rule(for: "delete_messages"), .confirm)
            LockdownMode.isEnabled = false
            XCTAssertEqual(permissions.rule(for: "delete_messages"), .confirm)
        }
    }

    func testMiniAppCategoryComesFromTheTargetPageWithoutBlockingWebsiteTools() {
        withDefaults {
            LockdownMode.isEnabled = true
            LockdownMode.setRule(.allow, for: .assistant)
            LockdownMode.setRule(.never, for: .miniApps)
            let permissions = LocalAgentPermissions(fullAccess: true)
            XCTAssertNil(LocalAgentPermissions.lockdownCategory(for: "mini_app_read"))
            XCTAssertEqual(permissions.rule(for: "mini_app_read"), .allow)
            for kind in ["mini_app", "game"] {
                let app = LocalAgentMiniApp(id: 1, kind: kind, title: "Bot", url: "https://example.com", bot: "bot", mainButton: nil, secondaryButton: nil, hasBackButton: false, hasSettings: false, isFront: true)
                XCTAssertEqual(app.lockdownCategory, .miniApps)
            }
            for kind in ["website", "instant_view"] {
                let app = LocalAgentMiniApp(id: 2, kind: kind, title: "Page", url: "https://example.com", bot: nil, mainButton: nil, secondaryButton: nil, hasBackButton: false, hasSettings: false, isFront: true)
                XCTAssertNil(app.lockdownCategory)
            }
        }
    }

    func testLocalCallHistoryIsNotACategoryAction() {
        XCTAssertNil(LocalAgentPermissions.lockdownCategory(for: "clear_call_history"))
    }

    func testDestructiveSubcommandsHaveCategoryWithoutBlockingReadCommands() {
        XCTAssertEqual(LocalAgentPermissions.lockdownCategory(for: "manage_scheduled", params: ["action": "cancel"]), .destructiveActions)
        XCTAssertNil(LocalAgentPermissions.lockdownCategory(for: "manage_scheduled", params: ["action": "send_now"]))
        XCTAssertNil(LocalAgentPermissions.lockdownCategory(for: "scheduled_messages"))
        for action in ["topic_action", "story_albums", "notification_sounds"] {
            XCTAssertEqual(LocalAgentPermissions.lockdownCategory(for: action, params: ["action": "delete"]), .destructiveActions)
            XCTAssertNil(LocalAgentPermissions.lockdownCategory(for: action, params: ["action": "list"]))
        }
    }

}
