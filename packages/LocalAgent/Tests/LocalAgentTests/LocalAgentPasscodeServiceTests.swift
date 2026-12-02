import XCTest
import SwiftSignalKit
@testable import LocalAgent

final class LocalAgentPasscodeServiceTests: LocalAgentTestCase {
    func testLockedServiceDoesNotRevealWhetherAnotherAccountIsAttached() {
        let environment = FakeEnvironment()
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("unused-agent-access-\(UUID().uuidString)")
        let service = LocalAgentActionService(accessStore: AIAgentAccessStore(url: url))
        service.attach(background: environment, account: "42", permissions: { LocalAgentPermissions() })
        defer { service.detach(background: "42") }
        environment.passcodeGate.setLocked(true)
        for chat in ["42-1", "99-1"] {
            XCTAssertThrowsError(try service.dispatcher(forChat: chat).get()) { error in
                XCTAssertEqual(error as? LocalAgentActionError, .passcodeLocked)
            }
        }
    }

    func testBackgroundServiceRoutesToTheConversationAccount() {
        let environment = FakeEnvironment()
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("unused-agent-access-\(UUID().uuidString)")
        let service = LocalAgentActionService(accessStore: AIAgentAccessStore(url: url))
        service.attach(background: environment, account: "42", permissions: { LocalAgentPermissions() })
        defer { service.detach(background: "42") }
        let finished = expectation(description: "Background account request")
        service.perform(action: "list_chats", params: [:], chatKey: "42-1") { result in
            if case let .failure(error) = result {
                XCTFail(error.text)
            }
            XCTAssertEqual(environment.recentChatLimits.count, 1)
            finished.fulfill()
        }
        wait(for: [finished], timeout: 2)
    }

    func testBackgroundServiceDiscardsResultWhenAccountDetaches() {
        let environment = FakeEnvironment()
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("unused-agent-access-\(UUID().uuidString)")
        let service = LocalAgentActionService(accessStore: AIAgentAccessStore(url: url))
        service.attach(background: environment, account: "42", permissions: { LocalAgentPermissions() })
        environment.onRecentChats = { service.detach(background: "42") }
        let finished = expectation(description: "Detached account result denied")
        service.perform(action: "list_chats", params: [:], chatKey: "42-1") { result in
            switch result {
            case let .failure(error):
                XCTAssertEqual(error, .passcodeLocked)
            case .success:
                XCTFail("Detached account result must not be delivered")
            }
            finished.fulfill()
        }
        wait(for: [finished], timeout: 2)
    }

    private func service(gate: LocalAgentPasscodeGate) -> AIAssistantService {
        return AIAssistantService(passcodeGate: gate, makeClient: { LocalAgentClient(socketPath: "/tmp/local-agent-unused-test-socket", requirement: nil) })
    }

    func testLockedAssistantDoesNotInvokeClientBody() {
        let gate = LocalAgentPasscodeGate()
        let finished = expectation(description: "Locked request failed")
        let signal: Signal<String, LocalAgentError> = service(gate: gate).perform { _ in
            XCTFail("Locked request must not execute")
            return .success("private")
        }
        let disposable = signal.start(next: { _ in
            XCTFail("Locked request must not disclose a result")
        }, error: { error in
            XCTAssertEqual(error, .agent(LocalAgentActionError.passcodeLocked.text))
            finished.fulfill()
        })
        defer { disposable.dispose() }
        wait(for: [finished], timeout: 2)
    }

    func testLockBetweenSignalCreationAndSubscriptionRevokesRequest() {
        let gate = LocalAgentPasscodeGate(locked: false)
        let signal: Signal<String, LocalAgentError> = service(gate: gate).perform { _ in
            XCTFail("Revoked queued request must not execute")
            return .success("private")
        }
        gate.setLocked(true)
        gate.setLocked(false)
        let finished = expectation(description: "Queued request revoked")
        let disposable = signal.start(next: { _ in
            XCTFail("Revoked request must not disclose a result")
        }, error: { error in
            XCTAssertEqual(error, .agent(LocalAgentActionError.passcodeLocked.text))
            finished.fulfill()
        })
        defer { disposable.dispose() }
        wait(for: [finished], timeout: 2)
    }

    func testAssistantDropsResultIfLockedWhileClientRuns() {
        let gate = LocalAgentPasscodeGate(locked: false)
        let finished = expectation(description: "In-flight result revoked")
        let signal: Signal<String, LocalAgentError> = service(gate: gate).perform { _ in
            XCTAssertTrue(LocalAgentOperationAccess.isAllowed)
            gate.setLocked(true)
            gate.setLocked(false)
            XCTAssertFalse(LocalAgentOperationAccess.isAllowed)
            return .success("private")
        }
        let disposable = signal.start(next: { _ in
            XCTFail("Stale result must not be delivered")
        }, error: { error in
            XCTAssertEqual(error, .agent(LocalAgentActionError.passcodeLocked.text))
            finished.fulfill()
        })
        defer { disposable.dispose() }
        wait(for: [finished], timeout: 2)
    }

    func testUnlockedAssistantDeliversNewRequest() {
        let gate = LocalAgentPasscodeGate()
        gate.setLocked(false)
        let finished = expectation(description: "New request succeeded")
        let disposable = service(gate: gate).perform { _ in Result<String, LocalAgentError>.success("new request") }.start(next: { value in
            XCTAssertEqual(value, "new request")
        }, error: { error in
            XCTFail(error.text)
            finished.fulfill()
        }, completed: { finished.fulfill() })
        defer { disposable.dispose() }
        wait(for: [finished], timeout: 2)
    }
}
