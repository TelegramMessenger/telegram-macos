import XCTest
@testable import LocalAgent

final class LocalAgentDestructiveActionTests: LocalAgentTestCase {
    func testDestructiveActionsAskEvenUnderFullAccess() {
        var permissions = LocalAgentPermissions(fullAccess: true)
        permissions.lockdown = false
        XCTAssertTrue(permissions.fullAccess)
        for action in LocalAgentPermissions.destructiveActions {
            XCTAssertNotNil(LocalAgentPermissions.defaultActions[action], "\(action) is a catalog action")
            XCTAssertEqual(permissions.rule(for: action), .confirm, action)
        }
        XCTAssertEqual(permissions.rule(for: "read_messages"), .allow)
        XCTAssertEqual(permissions.rule(for: "mute_chat"), .allow)
    }

    func testDestructiveDeleteNamesTheChatCountAndAudience() throws {
        let environment = FakeEnvironment()
        environment.approve = false
        var permissions = LocalAgentPermissions()
        permissions.lockdown = false
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { permissions })
        XCTAssertEqual(dispatcher.perform(action: "delete_messages", params: ["chat": "1", "message_ids": [3, 4], "for_everyone": true]).failureValue, .declined)
        let text = try XCTUnwrap(environment.confirmations.last?.text)
        XCTAssertTrue(text.contains("2 messages"), text)
        XCTAssertTrue(text.contains("for everyone"), text)
        XCTAssertFalse(environment.calls.contains { $0.hasPrefix("delete") })
    }
}
