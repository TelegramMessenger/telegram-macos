import Foundation

package final class WalletUICompletion<Value> {
    private var completion: ((Value) -> Void)?

    package init(_ completion: @escaping (Value) -> Void) {
        self.completion = completion
    }

    package func finish(_ value: Value) {
        guard let completion = self.completion else { return }
        self.completion = nil
        completion(value)
    }
}

package struct WalletPasswordRetryState {
    private var retriedWithoutRemovedPassword = false

    package init() {}

    package mutating func consumeRemovedPasswordRetry() -> Bool {
        guard !retriedWithoutRemovedPassword else { return false }
        retriedWithoutRemovedPassword = true
        return true
    }
}

package protocol WalletApprovalFailure: Error {
    var isCancellation: Bool { get }
}

package func walletBeginTonConnectApproval<Failure: WalletApprovalFailure>(isProcessing: Bool, requiresAuthorization: Bool, setProcessing: @escaping (Bool) -> Void, approve: @escaping (@escaping (Result<Void, Failure>) -> Void) -> Void, finish: @escaping () -> Void, close: @escaping () -> Void, connectionSucceeded: @escaping () -> Void, failure: @escaping () -> Void) {
    guard !isProcessing else { return }
    setProcessing(true)
    approve { result in
        switch result {
        case .success:
            finish()
            close()
            if !requiresAuthorization {
                connectionSucceeded()
            }
        case let .failure(error):
            setProcessing(false)
            if !error.isCancellation {
                failure()
            }
        }
    }
}

package final class WalletTonConnectCompletion {
    private var finished = false

    package init() {}

    package func finish() {
        finished = true
    }

    package func dismiss(close: () -> Void) {
        guard !finished else {
            return
        }
        finished = true
        close()
    }

    package func rejectAndClose(cancelled: () -> Void, close: () -> Void) {
        if !finished {
            finished = true
            cancelled()
        }
        close()
    }
}

package struct WalletTonConnectInputGate {
    package private(set) var acceptsInputAfter: TimeInterval = 0

    package init() {}

    package mutating func appear(now: TimeInterval, delay: TimeInterval) {
        acceptsInputAfter = now + max(0, delay)
    }

    package func allowsInput(now: TimeInterval) -> Bool {
        now >= acceptsInputAfter
    }
}
