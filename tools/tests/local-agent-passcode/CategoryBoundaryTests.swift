import XCTest
@testable import LocalAgent
@testable import LockdownMode

final class CategoryBoundaryTests: XCTestCase {
    func testDestructiveNeverRefusesBeforePromptOrEngine() {
        withDefaults {
            LockdownMode.setRule(.never, for: .destructiveActions)
            let environment = FakeEnvironment()
            let dispatcher = LocalAgentActionDispatcher(environment: environment)
            if case let .failure(error) = dispatcher.perform(action: "delete_messages", params: [:]) {
                XCTAssertEqual(error, .lockdown("delete_messages"))
            } else {
                XCTFail("Deletion must be refused")
            }
            XCTAssertEqual(environment.deletions, 0)
            XCTAssertTrue(environment.confirmations.isEmpty)
        }
    }

    func testExistingDeletionApprovalCarriesCategoryAndRechecksAfterApproval() {
        withDefaults {
            LockdownMode.setRule(.ask, for: .destructiveActions)
            let environment = FakeEnvironment()
            environment.onConfirm = { LockdownMode.setRule(.never, for: .destructiveActions) }
            let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: {
                var permissions = LocalAgentPermissions()
                permissions.actions["delete_messages"] = .confirm
                return permissions
            })
            if case .success = dispatcher.perform(action: "delete_messages", params: [:]) {
                XCTFail("A pending approval cannot bypass Never")
            }
            XCTAssertEqual(environment.confirmations.first?.lockdownCategory, .destructiveActions)
            XCTAssertEqual(environment.deletions, 0)
        }
    }

    private func withDefaults(_ test: () -> Void) {
        let suite = "CategoryBoundaryTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let previous = LockdownMode.defaults
        LockdownMode.defaults = defaults
        defer {
            defaults.removePersistentDomain(forName: suite)
            LockdownMode.defaults = previous
        }
        LockdownMode.isEnabled = true
        LockdownMode.setRule(.allow, for: .assistant)
        test()
    }
}
