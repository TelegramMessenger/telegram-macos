import Foundation

final class CheckoutPaymentSubmission {
    private(set) var isInFlight = false
    private(set) var isClosed = false

    func begin() -> Bool {
        guard !isClosed, !isInFlight else {
            return false
        }
        isInFlight = true
        return true
    }

    func finish() {
        isInFlight = false
    }

    func close() -> PaymentCheckoutCompletionStatus? {
        guard !isClosed else { return nil }
        isClosed = true
        return isInFlight ? nil : .cancelled
    }
}
