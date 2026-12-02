import XCTest
@testable import LocalAgent

private final class WidgetCalls {
    static var last: (LocalAgentWidgetTarget, LocalAgentWidgetCommand)?
}

extension FakeEnvironment {
    func liveWidgets() -> [[String: Any]]? {
        return [["chat": "1", "message_id": 5, "running": true], ["chat": "-200", "message_id": 7, "running": false], ["chat": "assistant", "message_id": 1048577, "running": true]]
    }

    func widget(_ target: LocalAgentWidgetTarget, _ command: LocalAgentWidgetCommand, timeout: TimeInterval) -> Result<Any, LocalAgentActionError>? {
        WidgetCalls.last = (target, command)
        return .success(["ok": true])
    }
}

final class WidgetActionTests: LocalAgentTestCase {
    private func dispatcher(_ permissions: LocalAgentPermissions = LocalAgentPermissions()) -> LocalAgentActionDispatcher {
        return LocalAgentActionDispatcher(environment: FakeEnvironment(), permissions: { permissions })
    }

    func testWidgetCommandsReachTheMessageOfTheResolvedChat() throws {
        _ = try dispatcher().perform(action: "widget_click", params: ["chat": "1", "message_id": 5, "element": 12]).get()
        XCTAssertEqual(WidgetCalls.last?.0, LocalAgentWidgetTarget(peer: 1, message: 5))
        XCTAssertEqual(WidgetCalls.last?.1, .click(element: 12, x: nil, y: nil, settleMs: 400, maxChars: 6000))
        _ = try dispatcher().perform(action: "widget_keys", params: ["chat": "assistant", "message_id": 1048577, "keys": ["ArrowLeft", "Enter"]]).get()
        XCTAssertEqual(WidgetCalls.last?.0, LocalAgentWidgetTarget(peer: nil, message: 1048577))
        XCTAssertEqual(WidgetCalls.last?.1, .keys(["ArrowLeft", "Enter"], settleMs: 400, maxChars: 6000))
    }

    func testClickNeedsAnElementOrAPoint() {
        guard case .failure(.invalid) = dispatcher().perform(action: "widget_click", params: ["chat": "1", "message_id": 5]) else {
            return XCTFail("a click without a target is refused")
        }
    }

    func testBlockedChatsHideTheirWidgets() throws {
        var permissions = LocalAgentPermissions()
        permissions.blockedChats = ["-200"]
        let listed = try dispatcher(permissions).perform(action: "widgets_list", params: [:]).get() as? [String: Any]
        let chats = (listed?["widgets"] as? [[String: Any]])?.compactMap { $0["chat"] as? String }
        XCTAssertEqual(chats, ["1", "assistant"])
        guard case .failure = dispatcher(permissions).perform(action: "widget_read", params: ["chat": "-200", "message_id": 7]) else {
            return XCTFail("a blocked chat's widget can't be read")
        }
    }

    func testReadOnlyAgentsCanReadButNotDriveWidgets() throws {
        let permissions = LocalAgentPermissions().limited(by: AIAgentAccess(level: .readOnly), allowedChats: nil)
        XCTAssertNoThrow(try dispatcher(permissions).perform(action: "widget_read", params: ["chat": "1", "message_id": 5]).get())
        for action in ["widget_click", "widget_keys", "widget_script"] {
            XCTAssertEqual(permissions.rule(for: action), .deny, action)
        }
    }
}
