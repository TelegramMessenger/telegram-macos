import PlatformServices
import StoreKit
import XCTest
@testable import PlatformMac

final class MacStoreTests: XCTestCase {
    private let queue = FakePaymentQueue()

    func testTransactionsReachTheObserverUntilItIsCancelled() throws {
        var log: [String] = []
        let observation = MacStore(queue: { [queue] in queue }).observe { event in
            switch event {
            case let .updated(purchases):
                for purchase in purchases {
                    var state = purchase.state.map { "\($0)" } ?? "unknown"
                    if case let .failed(error) = purchase.state { state = "failed " + Self.name(error) }
                    log.append("\(purchase.transactionIdentifier ?? "-") \(purchase.originalTransactionIdentifier ?? "-") \(purchase.productIdentifier) \(purchase.applicationUsername ?? "-") \(state)")
                    purchase.finish()
                }
            case .restored: log.append("restored")
            case let .restoreFailed(error): log.append("restore failed " + Self.name(error))
            }
        }
        let observer = try XCTUnwrap(queue.observers.first)
        observer.paymentQueue(queue, updatedTransactions: [
            FakeTransaction(nil, .purchasing), FakeTransaction("T1", .purchased), FakeTransaction("T2", .restored, original: FakeTransaction("T0", .purchased)), FakeTransaction("T3", .deferred)
        ])
        XCTAssertEqual(log, ["- - premium 7 purchasing", "T1 - premium 7 purchased", "T2 T0 premium 7 restored", "T3 - premium 7 deferred"])
        XCTAssertEqual(queue.finished, ["-", "T1", "T2", "T3"])

        log = []
        let unknown = 0, invalidClient = 1, cancelled = 2, notAllowed = 4, denied = 6, offline = 7
        let errors: [Error?] = [unknown, invalidClient, cancelled, notAllowed, denied, offline].map { SKError.Code(rawValue: $0).map { SKError($0) } } + [CocoaError(.fileNoSuchFile), nil]
        observer.paymentQueue(queue, updatedTransactions: errors.map { FakeTransaction("T", .failed, error: $0) })
        XCTAssertEqual(log.map { $0.components(separatedBy: "failed ").last }, ["other", "notAllowed", "cancelled", "notAllowed", "network", "network", "none", "none"])

        log = []
        observer.paymentQueueRestoreCompletedTransactionsFinished?(queue)
        observer.paymentQueue?(queue, restoreCompletedTransactionsFailedWithError: SKError(.paymentCancelled))
        XCTAssertEqual(log, ["restored", "restore failed cancelled"])
        observation.cancel()
        XCTAssertTrue(queue.observers.isEmpty)
    }

    func testAProductIsBoughtForItsUser() throws {
        var requests: [FakeProductsRequest] = [], products: [PlatformStoreProduct] = [], failures = 0
        let store = MacStore(queue: { [queue] in queue }, request: {
            requests.append(FakeProductsRequest(productIdentifiers: $0))
            return requests[requests.count - 1]
        })
        for _ in 0 ..< 2 {
            store.products(["premium"]) { result in
                switch result {
                case let .success(response): products += response
                case .failure: failures += 1
                }
            }
        }
        XCTAssertEqual(requests.map(\.started), [1, 1])
        autoreleasepool {
            requests[0].delegate?.productsRequest(requests[0], didReceive: FakeResponse())
            requests[1].delegate?.request?(requests[1], didFailWithError: CocoaError(.fileNoSuchFile))
        }
        XCTAssertEqual(failures, 1)
        XCTAssertTrue(requests.allSatisfy { $0.delegate == nil })
        let product = try XCTUnwrap(products.first)
        XCTAssertEqual(product.identifier, "premium")
        XCTAssertEqual(product.price, NSDecimalNumber(string: "9.99"))
        XCTAssertEqual(product.priceLocale.identifier, "en_US")
        if #available(macOS 10.14, *) { XCTAssertEqual(product.isSubscription, true) }

        store.buy(product, quantity: 3, username: "7")
        XCTAssertEqual(queue.payments.map { "\($0.quantity) \($0.productIdentifier) \($0.applicationUsername ?? "")" }, ["3 premium 7"])
    }

    func testOpenTransactionsAndPermissionsComeFromTheQueue() {
        let store = MacStore(queue: { [queue] in queue })
        queue.waiting = [FakeTransaction("T1", .purchased), FakeTransaction("T2", .failed)]
        store.purchases.forEach { $0.finish() }
        XCTAssertEqual(queue.finished, ["T1", "T2"])
        store.restorePurchases()
        XCTAssertEqual(queue.restores, 1)
        XCTAssertFalse(store.canMakePayments)
    }

    private static func name(_ error: PlatformStoreError?) -> String { error.map { "\($0.reason)" } ?? "none" }
}

private final class FakeTransaction: SKPaymentTransaction, @unchecked Sendable {
    private let fake: (id: String?, state: SKPaymentTransactionState, error: Error?, original: SKPaymentTransaction?)

    init(_ id: String?, _ state: SKPaymentTransactionState, error: Error? = nil, original: SKPaymentTransaction? = nil) {
        fake = (id, state, error, original)
        super.init()
    }

    override var transactionIdentifier: String? { fake.id }
    override var transactionState: SKPaymentTransactionState { fake.state }
    override var error: Error? { fake.error }
    override var original: SKPaymentTransaction? { fake.original }
    override var payment: SKPayment {
        let payment = SKMutablePayment()
        (payment.productIdentifier, payment.applicationUsername) = ("premium", "7")
        return payment
    }
}

private final class FakePaymentQueue: SKPaymentQueue, @unchecked Sendable {
    var observers: [SKPaymentTransactionObserver] = [], payments: [SKPayment] = [], finished: [String] = [], waiting: [SKPaymentTransaction] = [], restores = 0

    override class func canMakePayments() -> Bool { false }
    override func add(_ observer: SKPaymentTransactionObserver) { observers.append(observer) }
    override func remove(_ observer: SKPaymentTransactionObserver) { observers.removeAll { $0 === observer } }
    override func add(_ payment: SKPayment) { payments.append(payment) }
    override func restoreCompletedTransactions() { restores += 1 }
    override func finishTransaction(_ transaction: SKPaymentTransaction) { finished.append(transaction.transactionIdentifier ?? "-") }
    override var transactions: [SKPaymentTransaction] { waiting }
}

private final class FakeProduct: SKProduct, @unchecked Sendable {
    override var productIdentifier: String { "premium" }
    override var price: NSDecimalNumber { NSDecimalNumber(string: "9.99") }
    override var priceLocale: Locale { Locale(identifier: "en_US") }
    override var subscriptionGroupIdentifier: String? { "group" }
}

private final class FakeResponse: SKProductsResponse, @unchecked Sendable {
    override var products: [SKProduct] { [FakeProduct()] }
}

private final class FakeProductsRequest: SKProductsRequest {
    private(set) var started = 0

    override func start() { started += 1 }
}
