
final class CheckoutPaymentSubmission {
    private(set) var isInFlight = false

    func begin() -> Bool {
        guard !isInFlight else {
            return false
        }
        isInFlight = true
        return true
    }

    func finish() {
        isInFlight = false
    }
}
