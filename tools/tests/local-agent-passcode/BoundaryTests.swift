import XCTest
@testable import LocalAgent

final class BoundaryTests: XCTestCase {
    func testScreenAndPasscodeLockStatesAreIndependent() {
        let unlocked = LockNotificationsData()
        let passcode = unlocked.withUpdatedPasscodeLock(true)
        let screen = unlocked.withUpdatedScreenLock(true)
        XCTAssertNotEqual(passcode, unlocked)
        XCTAssertNotEqual(screen, unlocked)
        XCTAssertNotEqual(screen, passcode)
        XCTAssertEqual(passcode, passcode)
        XCTAssertEqual(screen, screen)
        XCTAssertTrue(passcode.isLocked)
        XCTAssertTrue(screen.isLocked)
        XCTAssertFalse(unlocked.isLocked)
        XCTAssertTrue(passcode.withUpdatedScreenLock(true).withUpdatedScreenLock(false).isLocked)
    }

    func testQueuedUIOperationIsRevokedAcrossUnlock() {
        let environment = TelegramAgentEnvironment()
        let access = LocalAgentOperationAccess(gates: [environment.passcodeGate])
        var invoked = false
        access.perform { environment.onMainAsync { invoked = true } }
        environment.passcodeGate.setLocked(true)
        environment.passcodeGate.setLocked(false)
        let drained = expectation(description: "Main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
        XCTAssertFalse(invoked)
    }

    func testUnlockedUIOperationsRunWithOriginalAuthorization() {
        let environment = TelegramAgentEnvironment()
        let access = LocalAgentOperationAccess(gates: [environment.passcodeGate])
        let finished = expectation(description: "UI operation")
        access.perform {
            environment.onMainAsync {
                XCTAssertTrue(LocalAgentOperationAccess.current === access)
                finished.fulfill()
            }
        }
        wait(for: [finished], timeout: 1)
    }

    func testSynchronousUIResultsFailClosed() {
        let environment = TelegramAgentEnvironment()
        environment.passcodeGate.setLocked(true)
        var touched = false
        environment.onMain { touched = true }
        let approved = environment.onMainBool { () -> Bool in touched = true; return true }
        let value = environment.onMain { () -> String? in touched = true; return "private" }
        XCTAssertFalse(touched)
        XCTAssertFalse(approved)
        XCTAssertNil(value)
    }

    func testWaitStopsWhenAccessIsRevoked() {
        let environment = TelegramAgentEnvironment()
        let access = LocalAgentOperationAccess(gates: [environment.passcodeGate])
        let semaphore = DispatchSemaphore(value: 0)
        environment.passcodeGate.setLocked(true)
        let began = Date()
        XCTAssertFalse(access.perform { environment.waitForAgentOperation(semaphore, timeout: 30) })
        XCTAssertLessThan(Date().timeIntervalSince(began), 1)
    }

    func testTransportReceivesOnlyLockErrorForRevokedResult() throws {
        let client = LocalAgentClient()
        _ = try client.completeAction(id: "request", result: .success(["secret": "private"]), isAuthorized: { false }).get()
        XCTAssertEqual(client.attempts.count, 1)
        XCTAssertEqual(client.attempts[0]["ok"] as? Bool, false)
        XCTAssertNil(client.attempts[0]["result"])
        XCTAssertEqual(client.attempts[0]["error"] as? String, LocalAgentActionError.passcodeLocked.text)
    }

    func testTransportRetryDoesNotResendRevokedPayload() throws {
        let client = LocalAgentClient()
        let gate = LocalAgentPasscodeGate(locked: false)
        let access = LocalAgentOperationAccess(gates: [gate])
        client.send = { body in
            if body["ok"] as? Bool == true {
                gate.setLocked(true)
                gate.setLocked(false)
                return .failure(.transport("connection closed"))
            }
            return .success((200, [:]))
        }
        _ = try client.completeAction(id: "request", result: .success(["secret": "private"]), isAuthorized: { access.isValid }).get()
        XCTAssertEqual(client.attempts.count, 2)
        XCTAssertEqual(client.attempts[1]["ok"] as? Bool, false)
        XCTAssertNil(client.attempts[1]["result"])
    }

    func testLockAfterAnsweredResultSendsNoSecondCompletion() throws {
        let client = LocalAgentClient()
        let gate = LocalAgentPasscodeGate(locked: false)
        let access = LocalAgentOperationAccess(gates: [gate])
        client.send = { _ in
            gate.setLocked(true)
            return .failure(.agent("HTTP 404"))
        }
        _ = client.completeAction(id: "request", result: .success(["secret": "private"]), isAuthorized: { access.isValid })
        XCTAssertEqual(client.attempts.count, 1)
        XCTAssertEqual(client.attempts[0]["ok"] as? Bool, true)
    }
}
