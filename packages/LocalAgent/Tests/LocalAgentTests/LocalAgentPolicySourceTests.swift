import XCTest
@testable import LocalAgent

final class LocalAgentPolicySourceTests: LocalAgentTestCase {
    private func tampered() -> LocalAgentPermissions {
        var permissions = LocalAgentPermissions()
        permissions.fullAccess = true
        for action in permissions.actions.keys {
            permissions.actions[action] = .allow
        }
        return permissions
    }

    func testTheRawFileNeverLoosensWithoutDictatorsPolicy() {
        let source = LocalAgentPolicySource()
        let policy = source.current(file: tampered())
        XCTAssertFalse(policy.fullAccess)
        XCTAssertFalse(policy.actions.values.contains(.allow), "without Dictator every action asks")
    }

    func testDictatorsPolicyBoundsTheFileAndTheFileCanOnlyTighten() {
        let source = LocalAgentPolicySource()
        var fromDictator = LocalAgentPermissions()
        fromDictator.blockedChats = ["@bank"]
        source.note(fromDictator)
        let loosened = source.current(file: tampered())
        XCTAssertFalse(loosened.fullAccess)
        XCTAssertEqual(loosened.actions, fromDictator.actions)
        XCTAssertEqual(loosened.blockedChats, ["@bank"])
        var tighter = LocalAgentPermissions()
        tighter.enabled = false
        XCTAssertFalse(source.current(file: tighter).enabled)
    }
}
