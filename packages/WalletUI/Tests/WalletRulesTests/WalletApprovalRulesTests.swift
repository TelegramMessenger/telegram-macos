import WalletRules
import XCTest

final class WalletApprovalRulesTests: XCTestCase {
    private enum Failure: WalletApprovalFailure {
        case network
        case cancelled

        var isCancellation: Bool { self == .cancelled }
    }

    private typealias Answer = (Result<Void, Failure>) -> Void

    func testAuthorizationCompletionIsSingleAndReentrantSafe() {
        var results: [Bool] = []
        var completion: WalletUICompletion<Bool>!
        completion = WalletUICompletion { result in
            results.append(result)
            completion.finish(false)
        }
        completion.finish(true)
        completion.finish(false)
        XCTAssertEqual(results, [true])
    }

    func testAuthorizationCancellationWinsIfItFinishesFirst() {
        var results: [Bool] = []
        let completion = WalletUICompletion<Bool> { results.append($0) }
        completion.finish(false)
        completion.finish(true)
        XCTAssertEqual(results, [false])
    }

    func testRemovedPasswordRetriesExactlyOnce() {
        var retry = WalletPasswordRetryState()
        XCTAssertTrue(retry.consumeRemovedPasswordRetry())
        XCTAssertFalse(retry.consumeRemovedPasswordRetry())
        XCTAssertFalse(retry.consumeRemovedPasswordRetry())
    }

    func testTonConnectSuccessFinishesBeforeCloseAndConnectionNotification() {
        var events: [String] = []
        var approve: ((Result<Void, Failure>) -> Void)?
        walletBeginTonConnectApproval(isProcessing: false, requiresAuthorization: false, setProcessing: { events.append("processing:\($0)") }, approve: { approve = $0; events.append("approve") }, finish: { events.append("finish") }, close: { events.append("close") }, connectionSucceeded: { events.append("notification") }, failure: { XCTFail() })
        XCTAssertEqual(events, ["processing:true", "approve"])
        approve?(.success(()))
        XCTAssertEqual(events, ["processing:true", "approve", "finish", "close", "notification"])
    }

    func testTonConnectDuplicateSubmitDoesNothing() {
        walletBeginTonConnectApproval(isProcessing: true, requiresAuthorization: false, setProcessing: { _ in XCTFail() }, approve: { (_: @escaping Answer) in XCTFail() }, finish: { XCTFail() }, close: { XCTFail() }, connectionSucceeded: { XCTFail() }, failure: { XCTFail() })
    }

    func testTonConnectOperationApprovalOmitsConnectionToast() {
        var events: [String] = []
        walletBeginTonConnectApproval(isProcessing: false, requiresAuthorization: true, setProcessing: { _ in events.append("processing") }, approve: { (callback: @escaping Answer) in events.append("approve"); callback(.success(())) }, finish: { events.append("finish") }, close: { events.append("close") }, connectionSucceeded: { XCTFail() }, failure: { XCTFail() })
        XCTAssertEqual(events, ["processing", "approve", "finish", "close"])
    }

    func testTonConnectErrorsAllowRetryAndSuppressCancellationAlert() {
        for error: Failure in [.network, .cancelled] {
            var processing: [Bool] = []
            var alerts = 0
            walletBeginTonConnectApproval(isProcessing: false, requiresAuthorization: false, setProcessing: { processing.append($0) }, approve: { (answer: @escaping Answer) in answer(.failure(error)) }, finish: { XCTFail() }, close: { XCTFail() }, connectionSucceeded: { XCTFail() }, failure: { alerts += 1 })
            XCTAssertEqual(processing, [true, false])
            XCTAssertEqual(alerts, error == .network ? 1 : 0)
        }
    }

    func testTonConnectRejectionRunsOnceAndStillClosesAfterSuccess() {
        let completion = WalletTonConnectCompletion()
        var events: [String] = []
        completion.rejectAndClose(cancelled: { events.append("reject"); completion.finish() }, close: { events.append("close") })
        completion.rejectAndClose(cancelled: { XCTFail() }, close: { events.append("close") })
        XCTAssertEqual(events, ["reject", "close", "close"])
    }

    func testTonConnectExternalDismissalClosesOnceWithoutRejecting() {
        let completion = WalletTonConnectCompletion()
        var closes = 0
        completion.dismiss {
            closes += 1
            completion.rejectAndClose(cancelled: { XCTFail() }, close: {})
        }
        completion.dismiss { XCTFail() }
        XCTAssertEqual(closes, 1)
        let approved = WalletTonConnectCompletion()
        approved.finish()
        approved.dismiss { XCTFail() }
    }

    func testGateLocksAgainWhenRearmedAfterItOpened() {
        var gate = WalletTonConnectInputGate()
        gate.appear(now: 10, delay: 0.75)
        XCTAssertTrue(gate.allowsInput(now: 11))
        gate.appear(now: 11, delay: 0.75)
        XCTAssertFalse(gate.allowsInput(now: 11.5))
        XCTAssertTrue(gate.allowsInput(now: 11.75))
    }

    func testDoubleClickCannotApproveBeforeWindowDelayAndReopeningResetsIt() {
        var gate = WalletTonConnectInputGate()
        gate.appear(now: 100, delay: 0.75)
        XCTAssertFalse(gate.allowsInput(now: 100))
        XCTAssertFalse(gate.allowsInput(now: 100.25))
        XCTAssertFalse(gate.allowsInput(now: 100.749))
        XCTAssertTrue(gate.allowsInput(now: 100.75))
        gate.appear(now: 200, delay: 0.75)
        XCTAssertFalse(gate.allowsInput(now: 200.5))
        XCTAssertTrue(gate.allowsInput(now: 200.75))
    }
}
