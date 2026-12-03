import XCTest
@testable import LocalAgent

final class LocalAgentLockdownTests: LocalAgentTestCase {
    func testLockdownTurnsFullAccessOffAndEveryWriteAsks() {
        var permissions = LocalAgentPermissions(fullAccess: true)
        permissions.lockdown = true
        XCTAssertTrue(permissions.fullAccess, "the stored choice is kept")
        XCTAssertEqual(permissions.rule(for: "read_messages"), .allow)
        for action in ["mute_chat", "send_message", "react", "pin_message", "mark_all_read", "delete_messages"] {
            XCTAssertEqual(permissions.rule(for: action), .confirm, action)
        }
        permissions.actions["mute_chat"] = .allow
        XCTAssertEqual(permissions.rule(for: "mute_chat"), .confirm, "an action the user allowed still asks in Lockdown Mode")
        permissions.lockdown = false
        XCTAssertEqual(permissions.rule(for: "mute_chat"), .allow)
    }

    func testLockdownDeniesUIControlWithAClearReason() {
        let environment = FakeEnvironment()
        var permissions = LocalAgentPermissions()
        permissions.lockdown = true
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { permissions })
        for action in ["ui_press", "ui_action", "ui_set_value"] {
            XCTAssertEqual(permissions.rule(for: action), .deny, action)
            let error = dispatcher.perform(action: action, params: ["id": "s1e1"]).failureValue
            XCTAssertEqual(error, .lockdown(action))
            XCTAssertTrue(error?.text.contains("Lockdown Mode is on") ?? false)
        }
        for action in ["ui_snapshot", "ui_scroll", "ui_focus"] {
            XCTAssertNotEqual(permissions.rule(for: action), .deny, action)
        }
        permissions.lockdown = false
        XCTAssertNotEqual(permissions.rule(for: "ui_press"), .deny)
    }
}
