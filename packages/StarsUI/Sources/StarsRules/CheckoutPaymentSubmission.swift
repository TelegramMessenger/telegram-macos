package final class CheckoutPaymentSubmission {
    package private(set) var isInFlight = false

    package init() {}

    package func begin() -> Bool {
        guard !isInFlight else {
            return false
        }
        isInFlight = true
        return true
    }

    package func finish() {
        isInFlight = false
    }
}
