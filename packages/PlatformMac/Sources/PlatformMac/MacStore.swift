import Foundation
import PlatformServices
import StoreKit

final class MacStore: PlatformStore {
    private let queue: () -> SKPaymentQueue
    private let request: (Set<String>) -> SKProductsRequest

    init(queue: @escaping () -> SKPaymentQueue = { .default() }, request: @escaping (Set<String>) -> SKProductsRequest = { SKProductsRequest(productIdentifiers: $0) }) {
        (self.queue, self.request) = (queue, request)
    }

    var canMakePayments: Bool { type(of: queue()).canMakePayments() }

    var purchases: [PlatformPurchase] {
        let queue = self.queue()
        return queue.transactions.map { MacPurchase($0, queue: queue) }
    }

    func receipt() throws -> Data? {
        guard let url = Bundle.main.appStoreReceiptURL, FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Data(contentsOf: url, options: .alwaysMapped)
    }

    func products(_ identifiers: Set<String>, completion: @escaping (Result<[PlatformStoreProduct], Error>) -> Void) {
        MacProductsRequest(completion).start(request(identifiers))
    }

    func buy(_ product: PlatformStoreProduct, quantity: Int, username: String) {
        guard let native = product.native as? SKProduct else { return }
        let payment = SKMutablePayment(product: native)
        payment.applicationUsername = username
        payment.quantity = quantity
        queue().add(payment)
    }

    func restorePurchases() { queue().restoreCompletedTransactions() }

    func observe(_ handler: @escaping (PlatformStoreEvent) -> Void) -> PlatformObservation {
        let queue = self.queue(), observer = MacStoreObserver(handler)
        queue.add(observer)
        return PlatformBlockObservation { queue.remove(observer) }
    }

    fileprivate static func error(_ error: Error?) -> PlatformStoreError? {
        guard let error = error as? SKError else { return nil }
        let reason: PlatformStoreError.Reason
        switch error.code {
        case .paymentCancelled: reason = .cancelled
        case .cloudServiceNetworkConnectionFailed, .cloudServicePermissionDenied: reason = .network
        case .paymentNotAllowed, .clientInvalid: reason = .notAllowed
        default: reason = .other
        }
        return PlatformStoreError(reason, message: error.localizedDescription)
    }
}

private final class MacStoreObserver: NSObject, SKPaymentTransactionObserver {
    private let handler: (PlatformStoreEvent) -> Void

    init(_ handler: @escaping (PlatformStoreEvent) -> Void) { self.handler = handler }

    func paymentQueue(_ queue: SKPaymentQueue, updatedTransactions transactions: [SKPaymentTransaction]) {
        handler(.updated(transactions.map { MacPurchase($0, queue: queue) }))
    }

    func paymentQueueRestoreCompletedTransactionsFinished(_ queue: SKPaymentQueue) { handler(.restored) }

    func paymentQueue(_ queue: SKPaymentQueue, restoreCompletedTransactionsFailedWithError error: Error) {
        handler(.restoreFailed(MacStore.error(error)))
    }
}

private final class MacPurchase: PlatformPurchase {
    private let transaction: SKPaymentTransaction
    private let queue: SKPaymentQueue

    init(_ transaction: SKPaymentTransaction, queue: SKPaymentQueue) {
        (self.transaction, self.queue) = (transaction, queue)
    }

    var transactionIdentifier: String? { transaction.transactionIdentifier }
    var originalTransactionIdentifier: String? { transaction.original?.transactionIdentifier }
    var productIdentifier: String { transaction.payment.productIdentifier }
    var applicationUsername: String? { transaction.payment.applicationUsername }

    var state: PlatformPurchaseState? {
        switch transaction.transactionState {
        case .purchasing: return .purchasing
        case .purchased: return .purchased
        case .failed: return .failed(MacStore.error(transaction.error))
        case .restored: return .restored
        case .deferred: return .deferred
        @unknown default: return nil
        }
    }

    func finish() { queue.finishTransaction(transaction) }
}

private final class MacProductsRequest: NSObject, SKProductsRequestDelegate {
    private let completion: (Result<[PlatformStoreProduct], Error>) -> Void
    private var running: (request: SKProductsRequest, delegate: MacProductsRequest)?

    init(_ completion: @escaping (Result<[PlatformStoreProduct], Error>) -> Void) { self.completion = completion }

    func start(_ request: SKProductsRequest) {
        running = (request, self)
        request.delegate = self
        request.start()
    }

    func productsRequest(_ request: SKProductsRequest, didReceive response: SKProductsResponse) {
        running = nil
        completion(.success(response.products.map { product in
            let isSubscription: Bool?
            if #available(macOS 10.14, *) {
                isSubscription = product.subscriptionGroupIdentifier != nil
            } else if #available(macOS 10.13.2, *) {
                isSubscription = product.subscriptionPeriod != nil
            } else {
                isSubscription = nil
            }
            return PlatformStoreProduct(identifier: product.productIdentifier, isSubscription: isSubscription, price: product.price, priceLocale: product.priceLocale, native: product)
        }))
    }

    func request(_ request: SKRequest, didFailWithError error: Error) {
        running = nil
        completion(.failure(error))
    }
}
