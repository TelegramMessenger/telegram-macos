import XCTest
@testable import LocalAgent

final class LocalAgentPasscodeTests: LocalAgentTestCase {
    private func failure(_ result: Result<Any, LocalAgentActionError>) -> LocalAgentActionError? {
        if case let .failure(error) = result {
            return error
        }
        return nil
    }

    func testGateStartsClosedUntilLockStateIsKnown() {
        let gate = LocalAgentPasscodeGate()
        XCTAssertTrue(gate.isLocked)
        XCTAssertNil(gate.acquire())
        gate.setLocked(false)
        XCTAssertTrue(gate.acquire()?.isValid == true)
    }

    func testUnlockDoesNotRestoreRevokedLeases() throws {
        let gate = LocalAgentPasscodeGate(locked: false)
        let lease = try XCTUnwrap(gate.acquire())
        gate.setLocked(false)
        XCTAssertTrue(lease.isValid)
        gate.setLocked(true)
        gate.setLocked(false)
        XCTAssertFalse(lease.isValid)
        XCTAssertTrue(gate.acquire()?.isValid == true)
    }

    func testAccountSwitchInvalidatesOperationsWithoutLockingNewRequests() throws {
        let gate = LocalAgentPasscodeGate(locked: false)
        let lease = try XCTUnwrap(gate.acquire())
        gate.invalidateOperations()
        XCTAssertFalse(lease.isValid)
        XCTAssertFalse(gate.isLocked)
        XCTAssertTrue(gate.acquire()?.isValid == true)
    }

    func testLockedRequestsDoNotReadEnvironment() {
        let environment = FakeEnvironment()
        environment.passcodeGate.setLocked(true)
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        XCTAssertEqual(failure(dispatcher.perform(action: "list_chats", params: [:])), .passcodeLocked)
        XCTAssertTrue(environment.recentChatLimits.isEmpty)
        XCTAssertTrue(environment.confirmations.isEmpty)
    }

    func testNewRequestWorksAfterUnlock() throws {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        environment.passcodeGate.setLocked(true)
        XCTAssertEqual(failure(dispatcher.perform(action: "list_chats", params: [:])), .passcodeLocked)
        environment.passcodeGate.setLocked(false)
        XCTAssertNotNil(try dispatcher.perform(action: "list_chats", params: [:]).get())
    }

    func testLockDuringReadSuppressesResultEvenAfterUnlock() {
        let environment = FakeEnvironment()
        environment.onRecentChats = {
            environment.passcodeGate.setLocked(true)
            environment.passcodeGate.setLocked(false)
        }
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        XCTAssertEqual(failure(dispatcher.perform(action: "list_chats", params: [:])), .passcodeLocked)
        XCTAssertEqual(environment.recentChatLimits.count, 1)
    }

    func testQueuedRequestCannotStartAfterLockAndUnlock() {
        let environment = FakeEnvironment()
        let operation = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() }).authorizedDispatcher()
        environment.passcodeGate.setLocked(true)
        environment.passcodeGate.setLocked(false)
        XCTAssertEqual(failure(operation.perform(action: "list_chats", params: [:])), .passcodeLocked)
        XCTAssertTrue(environment.recentChatLimits.isEmpty)
    }

    func testLockDuringConfirmationDoesNotSend() {
        let environment = FakeEnvironment()
        environment.onConfirm = {
            environment.passcodeGate.setLocked(true)
            environment.passcodeGate.setLocked(false)
        }
        var permissions = LocalAgentPermissions()
        permissions.lockdown = false
        permissions.actions["send_message"] = .confirm
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { permissions })
        XCTAssertEqual(failure(dispatcher.perform(action: "send_message", params: ["chat": "1", "text": "private"])), .passcodeLocked)
        XCTAssertEqual(environment.confirmations.count, 1)
        XCTAssertTrue(environment.sent.isEmpty)
    }

    func testBackgroundAccountUsesTheSamePasscodeGate() {
        let environment = FakeEnvironment()
        let foreground = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        let background = LocalAgentActionDispatcher(environment: environment, isBackground: true, permissions: { LocalAgentPermissions() })
        environment.passcodeGate.setLocked(true)
        XCTAssertEqual(failure(foreground.perform(action: "list_chats", params: [:])), .passcodeLocked)
        XCTAssertEqual(failure(background.perform(action: "list_chats", params: [:])), .passcodeLocked)
        XCTAssertTrue(environment.recentChatLimits.isEmpty)
    }

    func testRevokingDetachedAccountInvalidatesQueuedAndFutureRequests() {
        let environment = FakeEnvironment()
        let dispatcher = LocalAgentActionDispatcher(environment: environment, isBackground: true, permissions: { LocalAgentPermissions() })
        let queued = dispatcher.authorizedDispatcher()
        dispatcher.revoke()
        XCTAssertEqual(failure(queued.perform(action: "list_chats", params: [:])), .passcodeLocked)
        XCTAssertEqual(failure(dispatcher.perform(action: "list_chats", params: [:])), .passcodeLocked)
        XCTAssertTrue(environment.recentChatLimits.isEmpty)
    }

    func testBatchDoesNotRefreshAuthorizationBetweenCalls() {
        let environment = FakeEnvironment()
        environment.onRecentChats = {
            environment.passcodeGate.setLocked(true)
            environment.passcodeGate.setLocked(false)
        }
        let dispatcher = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
        let calls: [[String: Any]] = [["name": "list_chats"], ["name": "list_chats"]]
        XCTAssertEqual(failure(dispatcher.perform(action: "batch", params: ["calls": calls])), .passcodeLocked)
        XCTAssertEqual(environment.recentChatLimits.count, 1)
    }

    func testResultWaitingForDeliveryIsRedactedAfterLock() throws {
        let environment = FakeEnvironment()
        let operation = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() }).authorizedDispatcher()
        let result = operation.perform(action: "list_chats", params: [:])
        _ = try result.get()
        environment.passcodeGate.setLocked(true)
        environment.passcodeGate.setLocked(false)
        XCTAssertEqual(failure(operation.authorizedResult(result)), .passcodeLocked)
    }

    func testNestedOperationRestoresOriginalAuthorization() {
        let gate = LocalAgentPasscodeGate(locked: false)
        let outer = LocalAgentOperationAccess(gates: [gate])
        let inner = LocalAgentOperationAccess(gates: [gate])
        XCTAssertNil(LocalAgentOperationAccess.current)
        outer.perform {
            XCTAssertTrue(LocalAgentOperationAccess.current === outer)
            inner.perform {
                XCTAssertTrue(LocalAgentOperationAccess.current === inner)
                gate.setLocked(true)
                gate.setLocked(false)
                XCTAssertFalse(LocalAgentOperationAccess.isAllowed)
            }
            XCTAssertTrue(LocalAgentOperationAccess.current === outer)
            XCTAssertFalse(LocalAgentOperationAccess.isAllowed)
        }
        XCTAssertNil(LocalAgentOperationAccess.current)
    }

    func testNestedRequestCannotRenewRevokedParentAuthorization() {
        let environment = FakeEnvironment()
        let parent = LocalAgentOperationAccess(gates: [environment.passcodeGate])
        parent.perform {
            environment.passcodeGate.setLocked(true)
            environment.passcodeGate.setLocked(false)
            let nested = LocalAgentActionDispatcher(environment: environment, permissions: { LocalAgentPermissions() })
            XCTAssertEqual(failure(nested.perform(action: "list_chats", params: [:])), .passcodeLocked)
        }
        XCTAssertTrue(environment.recentChatLimits.isEmpty)
    }
}
