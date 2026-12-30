import XCTest
import PlatformServices
import SwiftSignalKit
import TelegramCore
import TelegramContext
@testable import TelegramHelpers

private let annual = "org.telegram.telegramPremium.annual"
private let starsTopup = "org.telegram.telegramStars.topup.x100"
private let accountPeerId = "1000"

#if !canImport(ObjectiveC)
private func autoreleasepool<Result>(invoking body: () throws -> Result) rethrows -> Result { try body() }
#endif

private final class Locked<Value> {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) {
        self.value = value
    }

    func with<Result>(_ f: (inout Value) -> Result) -> Result {
        self.lock.lock()
        defer {
            self.lock.unlock()
        }
        return f(&self.value)
    }

    var current: Value {
        return self.with { $0 }
    }
}

private final class FakeTransaction: PlatformPurchase {
    let transactionIdentifier: String?
    let originalTransactionIdentifier: String? = nil
    let productIdentifier: String
    let applicationUsername: String?
    let state: PlatformPurchaseState?
    weak var queue: FakePaymentQueue?

    init(_ identifier: String?, _ state: PlatformPurchaseState?, product: String, user: String? = accountPeerId) {
        self.transactionIdentifier = identifier
        self.state = state
        self.productIdentifier = product
        self.applicationUsername = user
    }

    func finish() {
        self.queue?.finished.with { $0.append(self.transactionIdentifier ?? "") }
    }
}

private final class FakePaymentQueue: PlatformStore {
    let canMakePayments: Bool
    let finished = Locked<[String]>([])
    let addedPayments = Locked<[String]>([])
    let restoreRequests = Locked<Int>(0)
    let queuedTransactions = Locked<[FakeTransaction]>([])
    let productRequests = Locked<[(Result<[PlatformStoreProduct], Error>) -> Void]>([])
    let handler = Locked<((PlatformStoreEvent) -> Void)?>(nil)

    init(canMakePayments: Bool = true) {
        self.canMakePayments = canMakePayments
    }

    var purchases: [PlatformPurchase] {
        return self.queued(self.queuedTransactions.current)
    }

    func receipt() -> Data? {
        return Data("receipt".utf8)
    }

    func products(_ identifiers: Set<String>, completion: @escaping (Result<[PlatformStoreProduct], Error>) -> Void) {
        self.productRequests.with { $0.append(completion) }
    }

    func buy(_ product: PlatformStoreProduct, quantity: Int, username: String) {
        self.addedPayments.with { $0.append("\(quantity) \(product.identifier) \(username)") }
    }

    func restorePurchases() {
        self.restoreRequests.with { $0 += 1 }
    }

    func observe(_ handler: @escaping (PlatformStoreEvent) -> Void) -> PlatformObservation {
        self.handler.with { $0 = handler }
        return PlatformBlockObservation { self.handler.with { $0 = nil } }
    }

    func queued(_ transactions: [FakeTransaction]) -> [PlatformPurchase] {
        transactions.forEach { $0.queue = self }
        return transactions
    }
}

private func storeProduct(_ identifier: String, isSubscription: Bool? = nil) -> PlatformStoreProduct {
    return PlatformStoreProduct(identifier: identifier, isSubscription: isSubscription, price: NSDecimalNumber(string: "9.99"), priceLocale: Locale(identifier: "en_US"))
}

private final class FakeServer {
    final class Request {
        let purpose: AppStoreTransactionPurpose
        fileprivate var subscriber: Subscriber<Never, AssignAppStoreTransactionError>?
        fileprivate var replied = false
        fileprivate var cancelled = false

        init(purpose: AppStoreTransactionPurpose) {
            self.purpose = purpose
        }
    }

    private let state = Locked<[Request]>([])

    var requests: [Request] {
        return self.state.current
    }

    func isCancelled(_ index: Int) -> Bool {
        return self.state.with { $0[index].cancelled }
    }

    func send(_ receipt: Data, _ purpose: AppStoreTransactionPurpose) -> Signal<Never, AssignAppStoreTransactionError> {
        return Signal { subscriber in
            let request = Request(purpose: purpose)
            request.subscriber = subscriber
            self.state.with { $0.append(request) }
            return ActionDisposable {
                self.state.with { _ in
                    if !request.replied {
                        request.cancelled = true
                    }
                }
            }
        }
    }

    func succeed(_ index: Int) {
        self.reply(index, error: nil)
    }

    func fail(_ index: Int) {
        self.reply(index, error: .generic)
    }

    private func reply(_ index: Int, error: AssignAppStoreTransactionError?) {
        let subscriber = self.state.with { requests -> Subscriber<Never, AssignAppStoreTransactionError>? in
            requests[index].replied = true
            return requests[index].subscriber
        }
        if let error {
            subscriber?.putError(error)
        } else {
            subscriber?.putCompletion()
        }
    }
}

private final class FakePendingStore {
    private let states = Locked<[String: Data]>([:])

    func state(_ productId: String) -> PendingInAppPurchaseState? {
        return self.states.current[productId].flatMap { try? JSONDecoder().decode(PendingInAppPurchaseState.self, from: $0) }
    }

    func set(_ productId: String, _ state: PendingInAppPurchaseState?) {
        self.states.with { $0[productId] = state.flatMap { try? JSONEncoder().encode($0) } }
    }

    func get(_ productId: String) -> Signal<PendingInAppPurchaseState?, NoError> {
        return Signal { subscriber in
            subscriber.putNext(self.state(productId))
            subscriber.putCompletion()
            return EmptyDisposable
        }
    }

    func update(_ productId: String, _ state: PendingInAppPurchaseState?) -> Signal<Never, NoError> {
        return Signal { subscriber in
            self.set(productId, state)
            subscriber.putCompletion()
            return EmptyDisposable
        }
    }
}

private final class Harness {
    let queue: FakePaymentQueue
    let server: FakeServer
    let pending: FakePendingStore
    let manager: InAppPurchaseManager

    var productRequests: Locked<[(Result<[PlatformStoreProduct], Error>) -> Void]> {
        return self.queue.productRequests
    }

    init(queue: FakePaymentQueue = FakePaymentQueue(), pending: FakePendingStore = FakePendingStore()) {
        let server = FakeServer()
        self.queue = queue
        self.server = server
        self.pending = pending
        self.manager = InAppPurchaseManager(environment: InAppPurchaseEnvironment(
            accountPeerId: accountPeerId,
            store: queue,
            sendReceipt: { receipt, purpose in
                return server.send(receipt, purpose)
            },
            pendingState: { productId in
                return pending.get(productId)
            },
            updatePendingState: { productId, state in
                return pending.update(productId, state)
            }
        ))
    }

    func settle() {
        for _ in 0 ..< 4 {
            self.manager.stateQueue.sync {
            }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.005))
        }
    }

    func loadProducts(_ productIds: [String]) {
        self.settle()
        guard let request = self.productRequests.current.last else {
            XCTFail("No products request")
            return
        }
        request(.success(productIds.map { storeProduct($0) }))
        self.settle()
    }

    func setPendingPurchase(_ productId: String, _ purpose: PendingInAppPurchaseState.Purpose) {
        self.pending.set(productId, PendingInAppPurchaseState(productId: productId, purpose: purpose))
    }

    func deliver(_ transactions: [FakeTransaction]) {
        self.queue.handler.current?(.updated(self.queue.queued(transactions)))
        self.settle()
    }
}

private let giveaway = "org.telegram.telegramPremium.threeMonths.code_x5"
private let channel = EnginePeer.Id(7_000_000_001)
private let otherChannels = [EnginePeer.Id(1), EnginePeer.Id(2)]

private func isSubscription(_ purpose: AppStoreTransactionPurpose) -> Bool {
    if case .subscription = purpose {
        return true
    }
    return false
}

private func isRestore(_ purpose: AppStoreTransactionPurpose) -> Bool {
    if case .restore = purpose {
        return true
    }
    return false
}

final class InAppPurchaseManagerTests: XCTestCase {
    override class func setUp() {
        super.setUp()
        let logger = Logger(rootPath: NSTemporaryDirectory(), basePath: NSTemporaryDirectory())
        logger.logToFile = false
        logger.logToConsole = false
        Logger.setSharedLogger(logger)
    }

    func testRedeliveriesWhileTheReceiptIsBeingAssignedNeitherResendNorCancelIt() {
        let harness = Harness()
        harness.loadProducts([annual])
        harness.setPendingPurchase(annual, .subscription)
        let transaction = FakeTransaction("T1", .purchased, product: annual)

        harness.deliver([transaction])
        XCTAssertEqual(harness.server.requests.count, 1)

        for _ in 0 ..< 500 {
            harness.queue.handler.current?(.updated([transaction]))
        }
        harness.settle()

        XCTAssertEqual(harness.server.requests.count, 1)
        XCTAssertFalse(harness.server.isCancelled(0))
        XCTAssertEqual(harness.queue.finished.current, [])

        harness.server.succeed(0)
        harness.settle()

        XCTAssertEqual(harness.queue.finished.current, ["T1"])
        XCTAssertNil(harness.pending.state(annual))
    }

    func testRedeliveryAfterSuccessfulAssignmentFinishesTheTransactionWithoutSendingAgain() {
        let harness = Harness()
        harness.loadProducts([annual])
        harness.setPendingPurchase(annual, .subscription)
        let transaction = FakeTransaction("T1", .purchased, product: annual)

        harness.deliver([transaction])
        harness.server.succeed(0)
        harness.settle()

        harness.deliver([transaction])
        harness.deliver([transaction])

        XCTAssertEqual(harness.server.requests.count, 1)
        XCTAssertEqual(harness.queue.finished.current, ["T1", "T1", "T1"])
    }

    func testTerminalErrorFinishesTheTransactionClearsThePendingPurchaseAndStopsResending() {
        let harness = Harness()
        harness.loadProducts([annual])
        harness.setPendingPurchase(annual, .subscription)
        let transaction = FakeTransaction("T1", .purchased, product: annual)

        harness.deliver([transaction])
        harness.server.fail(0)
        harness.settle()

        XCTAssertEqual(harness.queue.finished.current, ["T1"])
        XCTAssertNil(harness.pending.state(annual))

        harness.deliver([transaction])

        XCTAssertEqual(harness.server.requests.count, 1)
        XCTAssertEqual(harness.queue.finished.current, ["T1", "T1"])
    }

    func testOnlyTheSentTransactionsAreFinished() {
        let harness = Harness()
        harness.loadProducts([annual, starsTopup])
        harness.setPendingPurchase(annual, .subscription)

        harness.deliver([
            FakeTransaction("T1", .purchased, product: annual),
            FakeTransaction("T2", .purchased, product: annual, user: "2000"),
            FakeTransaction(nil, .purchasing, product: starsTopup),
            FakeTransaction("T4", .restored, product: annual)
        ])
        XCTAssertEqual(harness.server.requests.count, 1)

        harness.server.fail(0)
        harness.settle()

        XCTAssertEqual(harness.queue.finished.current, ["T1"])
    }

    func testPurchasedTransactionWithoutAPendingPurchaseIsFinishedWithoutSendingTheReceipt() {
        let harness = Harness()
        harness.loadProducts([annual])

        harness.deliver([FakeTransaction("T1", .purchased, product: annual)])

        XCTAssertEqual(harness.server.requests.count, 0)
        XCTAssertEqual(harness.queue.finished.current, ["T1"])
    }

    func testReceiptIsSentOnceWhenProductsArriveAndRedeliveriesBeforeThatAreIgnored() {
        let harness = Harness()
        harness.settle()
        harness.setPendingPurchase(annual, .subscription)
        let transaction = FakeTransaction("T1", .purchased, product: annual)

        for _ in 0 ..< 20 {
            harness.deliver([transaction])
        }
        XCTAssertEqual(harness.server.requests.count, 0)
        XCTAssertEqual(harness.productRequests.current.count, 1)

        harness.loadProducts([annual])

        XCTAssertEqual(harness.server.requests.count, 1)
        XCTAssertTrue(isSubscription(harness.server.requests[0].purpose))
    }

    func testProductsAreRequestedOnlyOnceAfterTheyArrive() {
        let harness = Harness()
        harness.loadProducts([annual])
        harness.setPendingPurchase(annual, .subscription)

        for _ in 0 ..< 50 {
            let _ = harness.manager.availableProducts
        }
        for index in 0 ..< 10 {
            harness.deliver([FakeTransaction("T\(index)", .purchased, product: annual)])
        }

        XCTAssertEqual(harness.productRequests.current.count, 1)
        XCTAssertEqual(harness.server.requests.count, 10)
    }

    func testFailedProductsRequestIsRetriedOnTheNextAccess() {
        let harness = Harness()
        harness.settle()
        XCTAssertEqual(harness.productRequests.current.count, 1)

        let _ = harness.manager.availableProducts
        harness.settle()
        XCTAssertEqual(harness.productRequests.current.count, 1)

        harness.productRequests.current[0](.failure(NSError(domain: "test", code: 1)))
        harness.settle()
        let _ = harness.manager.availableProducts
        harness.settle()

        XCTAssertEqual(harness.productRequests.current.count, 2)
    }

    func testPurchaseSendsTheReceiptWithItsPurposeAndClearsThePendingPurchase() {
        let harness = Harness()
        harness.loadProducts([annual])
        var purchasedIds: [String] = []
        var errors: [InAppPurchaseError] = []

        let disposable = harness.manager.buyProduct(InAppPurchaseProduct(storeProduct(annual)), quantity: 3, purpose: .subscription).start(next: { state in
            if case let .purchased(transactionId) = state {
                purchasedIds.append(transactionId)
            }
        }, error: { error in
            errors.append(error)
        })
        harness.settle()
        XCTAssertEqual(harness.queue.addedPayments.current, ["3 \(annual) \(accountPeerId)"])

        harness.deliver([FakeTransaction(nil, .purchasing, product: annual)])
        guard let pendingPurchase = harness.pending.state(annual), case .subscription = pendingPurchase.purpose else {
            XCTFail("The purchase purpose was not stored")
            return
        }

        harness.deliver([FakeTransaction("T1", .purchased, product: annual)])
        XCTAssertEqual(purchasedIds, ["T1"])
        XCTAssertEqual(harness.server.requests.count, 1)
        XCTAssertTrue(isSubscription(harness.server.requests[0].purpose))

        harness.server.succeed(0)
        harness.settle()

        XCTAssertEqual(harness.queue.finished.current, ["T1"])
        XCTAssertNil(harness.pending.state(annual))
        XCTAssertEqual(errors, [])
        disposable.dispose()
    }

    func testAnotherOrderCannotReplaceTheBuyerBeforeTheStoreAnswers() {
        let harness = Harness(), product = InAppPurchaseProduct(storeProduct(annual))
        harness.loadProducts([annual])
        var paid = false, refused = false
        let first = harness.manager.buyProduct(product, purpose: .subscription).start(next: { _ in paid = true })
        let second = harness.manager.buyProduct(product, purpose: .upgrade).start(error: { refused = $0 == .notAllowed })
        harness.deliver([FakeTransaction("T1", .purchased, product: annual)])
        XCTAssertTrue(refused && paid)
        XCTAssertEqual(harness.queue.addedPayments.current.count, 1)
        XCTAssertTrue(isSubscription(harness.server.requests[0].purpose))
        first.dispose()
        second.dispose()
    }

    func testOlderPurchaseRedeliveryCannotCompleteNewBuyerOfSameProduct() {
        for oldAssignmentHasFinished in [false, true] {
            let harness = Harness()
            harness.loadProducts([annual])
            harness.setPendingPurchase(annual, .upgrade)
            let old = FakeTransaction("T1", .purchased, product: annual)
            harness.deliver([old])
            XCTAssertEqual(harness.server.requests.count, 1)

            if oldAssignmentHasFinished {
                harness.server.succeed(0)
                harness.settle()
            }

            var purchasedIds: [String] = []
            let product = InAppPurchaseProduct(storeProduct(annual))
            let disposable = harness.manager.buyProduct(product, purpose: .subscription).start(next: { state in
                if case let .purchased(transactionId) = state {
                    purchasedIds.append(transactionId)
                }
            })
            harness.settle()
            harness.deliver([FakeTransaction(nil, .purchasing, product: annual)])

            harness.deliver([old])
            XCTAssertEqual(purchasedIds, [])
            XCTAssertEqual(harness.server.requests.count, 1)

            harness.deliver([FakeTransaction("T2", .purchased, product: annual)])
            XCTAssertEqual(purchasedIds, ["T2"])
            XCTAssertEqual(harness.server.requests.count, 2)
            disposable.dispose()
        }
    }

    func testFailedAssignmentOfAnOlderTransactionKeepsThePendingPurchaseOfANewerOne() {
        let harness = Harness()
        harness.loadProducts([annual])
        harness.setPendingPurchase(annual, .upgrade)

        harness.deliver([FakeTransaction("T1", .purchased, product: annual)])
        XCTAssertEqual(harness.server.requests.count, 1)

        var errors: [InAppPurchaseError] = []
        let disposable = harness.manager.buyProduct(InAppPurchaseProduct(storeProduct(annual)), quantity: 1, purpose: .subscription).start(error: { error in
            errors.append(error)
        })
        harness.settle()
        harness.deliver([FakeTransaction(nil, .purchasing, product: annual)])

        harness.server.fail(0)
        harness.settle()

        XCTAssertEqual(harness.queue.finished.current, ["T1"])
        XCTAssertEqual(errors, [])
        guard let pendingPurchase = harness.pending.state(annual), case .subscription = pendingPurchase.purpose else {
            XCTFail("The newer purchase lost its purpose")
            return
        }

        harness.deliver([FakeTransaction("T1", .purchased, product: annual)])

        XCTAssertEqual(harness.server.requests.count, 1)
        XCTAssertEqual(harness.queue.finished.current, ["T1", "T1"])
        disposable.dispose()
    }

    func testRestoreSendsTheReceiptWithTheRestorePurpose() {
        let harness = Harness()
        var results: [InAppPurchaseRestoreState] = []

        harness.manager.restorePurchases(completion: { result in
            results.append(result)
        })
        XCTAssertEqual(harness.queue.restoreRequests.current, 1)

        harness.queue.handler.current?(.restored)
        harness.settle()
        XCTAssertEqual(harness.server.requests.count, 1)
        XCTAssertTrue(isRestore(harness.server.requests[0].purpose))

        harness.server.succeed(0)
        harness.settle()

        XCTAssertEqual(results.count, 1)
        guard let result = results.first, case .succeed(false) = result else {
            XCTFail("Unexpected restore result")
            return
        }
    }

    func testAGiveawayPaidBeforeARelaunchIsStillAssigned() {
        let first = Harness()
        first.loadProducts([giveaway])
        let disposable = first.manager.buyProduct(InAppPurchaseProduct(storeProduct(giveaway)), purpose: .giveaway(boostPeer: channel, additionalPeerIds: otherChannels, countries: ["DE"], onlyNewSubscribers: true, showWinners: false, prizeDescription: "Prize", randomId: 77, untilDate: 1_800_000_000, currency: "USD", amount: 999)).start()
        first.settle()
        first.deliver([FakeTransaction(nil, .purchasing, product: giveaway)])
        disposable.dispose()

        let second = Harness(pending: first.pending)
        second.loadProducts([giveaway])
        second.deliver([FakeTransaction("T1", .purchased, product: giveaway)])

        XCTAssertEqual(second.server.requests.count, 1)
        guard let request = second.server.requests.first, case let .giveaway(boostPeer, additionalPeerIds, countries, onlyNewSubscribers, showWinners, prizeDescription, randomId, untilDate, _, _) = request.purpose else {
            XCTFail("The giveaway was lost")
            return
        }
        XCTAssertEqual(boostPeer, channel)
        XCTAssertEqual(additionalPeerIds, otherChannels)
        XCTAssertEqual(countries, ["DE"])
        XCTAssertTrue(onlyNewSubscribers)
        XCTAssertFalse(showWinners)
        XCTAssertEqual(prizeDescription, "Prize")
        XCTAssertEqual(randomId, 77)
        XCTAssertEqual(untilDate, 1_800_000_000)
        XCTAssertEqual(second.queue.finished.current, [])

        second.server.succeed(0)
        second.settle()
        XCTAssertEqual(second.queue.finished.current, ["T1"])
        XCTAssertNil(second.pending.state(giveaway))
    }

    func testEveryPurposeSurvivesStorage() {
        let purposes: [PendingInAppPurchaseState.Purpose] = [
            .subscription, .upgrade, .restore, .gift(peerId: channel),
            .giftCode(peerIds: otherChannels, boostPeer: channel, text: "Text", entities: [MessageTextEntity(range: 0 ..< 4, type: .Bold)]),
            .giftCode(peerIds: [], boostPeer: nil, text: nil, entities: nil),
            .giveaway(boostPeer: channel, additionalPeerIds: otherChannels, countries: ["DE", "FR"], onlyNewSubscribers: true, showWinners: true, prizeDescription: "Prize", randomId: -77, untilDate: 5),
            .giveaway(boostPeer: channel, additionalPeerIds: [], countries: [], onlyNewSubscribers: false, showWinners: false, prizeDescription: nil, randomId: 0, untilDate: 0),
            .stars(count: 100, peerId: channel), .stars(count: 100, peerId: nil), .starsGift(peerId: channel, count: 50),
            .starsGiveaway(stars: 500, boostPeer: channel, additionalPeerIds: otherChannels, countries: ["DE"], onlyNewSubscribers: false, showWinners: true, prizeDescription: nil, randomId: 9, untilDate: 10, users: 3)
        ]
        let store = FakePendingStore()
        for purpose in purposes {
            store.set(annual, PendingInAppPurchaseState(productId: annual, purpose: purpose))
            guard let state = store.state(annual) else {
                XCTFail("Lost \(purpose)")
                continue
            }
            XCTAssertEqual(state.productId, annual)
            XCTAssertEqual(String(describing: state.purpose), String(describing: purpose))
        }
    }

    func testBuyingFailsWhenPaymentsAreNotAllowed() {
        let harness = Harness(queue: FakePaymentQueue(canMakePayments: false))
        var errors: [InAppPurchaseError] = []

        let _ = harness.manager.buyProduct(InAppPurchaseProduct(storeProduct(annual)), quantity: 1, purpose: .subscription).start(error: { error in
            errors.append(error)
        })
        harness.settle()

        XCTAssertEqual(errors, [.cantMakePayments])
        XCTAssertEqual(harness.queue.addedPayments.current, [])
    }

    func testAFailedPaymentTellsTheBuyerWhyAndIsFinished() {
        let reasons: [(PlatformStoreError.Reason?, InAppPurchaseError)] = [(.cancelled, .cancelled), (.network, .network), (.notAllowed, .notAllowed), (.other, .generic), (nil, .generic)]
        for (reason, expected) in reasons {
            let harness = Harness()
            harness.loadProducts([annual])
            var errors: [InAppPurchaseError] = []
            let disposable = harness.manager.buyProduct(InAppPurchaseProduct(storeProduct(annual)), purpose: .subscription).start(error: { error in
                errors.append(error)
            })
            harness.settle()
            harness.deliver([FakeTransaction("T1", .deferred, product: annual), FakeTransaction("T1", nil, product: annual)])
            XCTAssertEqual(errors, [])

            harness.deliver([FakeTransaction("T1", .failed(reason.map { PlatformStoreError($0, message: "") }), product: annual)])
            XCTAssertEqual(errors, [expected])
            XCTAssertEqual(harness.queue.finished.current, ["T1"])
            disposable.dispose()
        }
    }

    func testAFailedRestoreIsReportedOnce() {
        let harness = Harness()
        var results: [InAppPurchaseRestoreState] = []
        harness.manager.restorePurchases(completion: { result in
            results.append(result)
        })
        harness.queue.handler.current?(.restoreFailed(PlatformStoreError(.network, message: "Offline")))
        harness.queue.handler.current?(.restored)
        harness.settle()

        guard results.count == 1, case .failed = results[0] else {
            XCTFail("Unexpected restore results \(results)")
            return
        }
        XCTAssertEqual(harness.server.requests.count, 0)
    }

    func testSubscriptionsAreRecognizedWithoutHelpFromTheStore() {
        XCTAssertTrue(InAppPurchaseProduct(storeProduct(starsTopup, isSubscription: true)).isSubscription)
        XCTAssertFalse(InAppPurchaseProduct(storeProduct(annual, isSubscription: false)).isSubscription)
        for (name, expected) in [("annual", true), ("semiannual", true), ("monthly", true), ("sixMonths", false), ("threeMonths.code_x1", false)] {
            XCTAssertEqual(InAppPurchaseProduct(storeProduct("org.telegram.telegramPremium." + name)).isSubscription, expected, name)
        }
    }

    func testTheStoreIsObservedAsLongAsTheManagerLives() {
        let queue = FakePaymentQueue()
        autoreleasepool {
            let harness = Harness(queue: queue)
            harness.settle()
            XCTAssertNotNil(queue.handler.current)
        }
        XCTAssertNil(queue.handler.current)
    }

    func testFinishAllTransactionsFinishesEveryQueuedTransaction() {
        let harness = Harness()
        harness.queue.queuedTransactions.with {
            $0 = [
                FakeTransaction("T1", .purchased, product: annual),
                FakeTransaction("T2", .failed(nil), product: starsTopup)
            ]
        }

        harness.manager.finishAllTransactions()

        XCTAssertEqual(harness.queue.finished.current, ["T1", "T2"])
    }
}
