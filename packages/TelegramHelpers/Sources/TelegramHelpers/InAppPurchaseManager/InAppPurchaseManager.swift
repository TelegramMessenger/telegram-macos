import Foundation
import SwiftSignalKit
import PlatformServices
import TelegramCore
import InAppSettings
import TelegramContext

private let productIdentifiers: Set<String> = {
    let durations = ["threeMonths", "sixMonths", "twelveMonths"]
    let codes = [1, 5, 10].flatMap { count in durations.map { "\($0).code_x\(count)" } }
    let premium = (["annual", "semiannual", "monthly"] + durations + codes).map { "org.telegram.telegramPremium." + $0 }
    let bundles = [15, 25, 50, 75, 100, 150, 250, 350, 500, 750, 1000, 1500, 2500, 5000, 10000, 25000, 35000]
    return Set(premium + bundles.map { "org.telegram.telegramStars.topup.x\($0)" })
}()

public final class InAppPurchaseManager {
    public typealias Product = InAppPurchaseProduct
    public typealias PurchaseState = InAppPurchaseState
    public typealias PurchaseError = InAppPurchaseError
    public typealias RestoreState = InAppPurchaseRestoreState

    private final class PaymentTransactionContext {
        let purpose: PendingInAppPurchaseState.Purpose
        let subscriber: Subscriber<PurchaseState, PurchaseError>
        
        init(_ purpose: AppStoreTransactionPurpose, _ subscriber: Subscriber<PurchaseState, PurchaseError>) {
            self.purpose = .init(appStorePurpose: purpose)
            self.subscriber = subscriber
        }
    
        func purchased(_ id: String?) {
            guard let id else { return subscriber.putError(.generic) }
            subscriber.putNext(.purchased(transactionId: id))
            subscriber.putCompletion()
        }

        func failed(_ error: PlatformStoreError?) {
            switch error?.reason {
            case .cancelled: subscriber.putError(.cancelled)
            case .network: subscriber.putError(.network)
            case .notAllowed: subscriber.putError(.notAllowed)
            default: subscriber.putError(.generic)
            }
        }
    }
    
    private let environment: InAppPurchaseEnvironment
    
    private var products: [Product] = []
    private var productsPromise = Promise<[Product]>([])
    private var isRequestingProducts = false
    private var purchaseObservation: PlatformObservation?
    
    let stateQueue = Queue()
    private var paymentContexts: [String: PaymentTransactionContext] = [:]
    private var assignments = TransactionAssignments()
        
    private var onRestoreCompletion: ((RestoreState) -> Void)?
    
    private let disposableSet = DisposableDict<String>()
    
    public convenience init(engine: TelegramEngine) {
        self.init(environment: .live(engine: engine))
    }

    init(environment: InAppPurchaseEnvironment) {
        self.environment = environment
        
        self.purchaseObservation = environment.store?.observe { [weak self] event in
            switch event {
            case let .updated(transactions):
                self?.update(transactions)
            case .restored:
                self?.finishRestoring()
            case .restoreFailed:
                self?.failRestoring()
            }
        }
        self.requestProducts()
    }
    
    public var canMakePayments: Bool {
        return self.environment.store?.canMakePayments == true
    }
    
    private func requestProducts() {
        Queue.mainQueue().async { [weak self] in
            guard let self, let store = self.environment.store, self.products.isEmpty, !self.isRequestingProducts else {
                return
            }
            Logger.shared.log("InAppPurchaseManager", "Requesting products")
            self.isRequestingProducts = true
            store.products(productIdentifiers) { [weak self] result in
                Queue.mainQueue().async {
                    self?.finishProductsRequest(result)
                }
            }
        }
    }
    
    public var availableProducts: Signal<[Product], NoError> {
        self.requestProducts()
        return self.productsPromise.get()
    }
    
    public func restorePurchases(completion: @escaping (RestoreState) -> Void) {
        Logger.shared.log("InAppPurchaseManager", "Restoring purchases")
        guard let store = self.environment.store else {
            completion(.failed)
            return
        }
        self.onRestoreCompletion = completion
        store.restorePurchases()
    }
    
    public func finishAllTransactions() {
        Logger.shared.log("InAppPurchaseManager", "Finishing all transactions")
        
        self.environment.store?.purchases.forEach { $0.finish() }
    }
    
    public func buyProduct(_ product: Product, quantity: Int32 = 1, purpose: AppStoreTransactionPurpose) -> Signal<PurchaseState, PurchaseError> {
        guard let store = environment.store, store.canMakePayments else { return .fail(.cantMakePayments) }
        guard let item = product.storeProduct as? PlatformStoreProduct else { return .fail(.generic) }
        return Signal { [self] subscriber in
            let context = PaymentTransactionContext(purpose, subscriber)
            var claimed = false
            stateQueue.sync {
                guard self.paymentContexts[product.id] == nil else { return }
                self.paymentContexts[product.id] = context
                claimed = true
            }
            guard claimed else { subscriber.putError(.notAllowed); return EmptyDisposable }
            store.buy(item, quantity: Int(quantity), username: environment.accountPeerId)
            return ActionDisposable { [weak context] in
                self.stateQueue.async {
                    if self.paymentContexts[product.id] === context { self.paymentContexts[product.id] = nil }
                }
            }
        }
    }
    
    private func finishProductsRequest(_ result: Result<[PlatformStoreProduct], Error>) {
        isRequestingProducts = false
        guard case let .success(response) = result else { return }
        products = response.map(Product.init)
        productsPromise.set(.single(products))
    }
    
    private func receiptData() -> Data? { try? environment.store?.receipt() }
    
    private func update(_ transactions: [PlatformPurchase]) {
        stateQueue.async { [self] in
            let contexts = paymentContexts
            var purchased: [PlatformPurchase] = []
            for tx in transactions {
                if let name = tx.applicationUsername, name != environment.accountPeerId { continue }
                let product = tx.productIdentifier, buyer = contexts[product]
                switch tx.state {
                case .purchased:
                    switch assignments.status(of: tx.transactionIdentifier) {
                    case .new: purchased.append(tx); buyer?.purchased(tx.transactionIdentifier)
                    case .inProgress: break
                    case .finished: tx.finish()
                    }
                case .restored: buyer?.purchased(tx.transactionIdentifier)
                case let .failed(error): tx.finish(); buyer?.failed(error)
                case .purchasing:
                    if let buyer {
                        _ = environment.updatePendingState(product, PendingInAppPurchaseState(productId: product, purpose: buyer.purpose)).startStandalone()
                    }
                case .deferred, nil: break
                }
            }
            guard let id = purchased.first?.productIdentifier else { return }
            let product = availableProducts |> filter { !$0.isEmpty } |> take(1) |> map { $0.first { $0.id == id } }
            let pending = contexts[id].map { Signal<PendingInAppPurchaseState.Purpose?, NoError>.single($0.purpose) }
                ?? (environment.pendingState(id) |> map { $0?.purpose })
            let receipt = receiptData() ?? Data()
            let ids = purchased.compactMap { $0.transactionIdentifier }
            assignments.begin(ids)
            let assign = combineLatest(product, pending) |> take(1) |> castError(AssignAppStoreTransactionError.self)
                |> mapToSignal { [environment] item, purpose -> Signal<Never, AssignAppStoreTransactionError> in
                    guard let purpose else { return .complete() }
                    return environment.sendReceipt(receipt, purpose.appStorePurpose(product: item))
                }
            let complete: (Bool) -> Void = { [weak self, purchased] failed in
                self?.completeAssignment(of: purchased, paymentContexts: contexts, failed: failed)
            }
            disposableSet.set(assign.start(error: { _ in complete(true) }, completed: { complete(false) }), forKey: ids.joined(separator: ", "))
        }
    }
    
    private func completeAssignment(of transactions: [PlatformPurchase], paymentContexts: [String: PaymentTransactionContext], failed: Bool) {
        self.stateQueue.async {
            self.assignments.end(transactions.compactMap { $0.transactionIdentifier })
            
            for productIdentifier in Set(transactions.map { $0.productIdentifier }) {
                let context = self.paymentContexts[productIdentifier]
                if let context, context !== paymentContexts[productIdentifier] {
                    continue
                }
                if failed, let context {
                    context.subscriber.putError(.assignFailed)
                }
                let _ = self.environment.updatePendingState(productIdentifier, nil).start()
            }
            
            for transaction in transactions {
                transaction.finish()
            }
        }
    }
    
    private func finishRestoring() {
        Queue.mainQueue().async {
            if let onRestoreCompletion = self.onRestoreCompletion {
                Logger.shared.log("InAppPurchaseManager", "Transactions restoration finished")
                self.onRestoreCompletion = nil
                
                if let receiptData = self.receiptData() {
                    self.disposableSet.set(
                        self.environment.sendReceipt(receiptData, .restore).start(error: { error in
                            Queue.mainQueue().async {
                                if case .serverProvided = error {
                                    onRestoreCompletion(.succeed(true))
                                } else {
                                    onRestoreCompletion(.succeed(false))
                                }
                            }
                        }, completed: {
                            Queue.mainQueue().async {
                                onRestoreCompletion(.succeed(false))
                            }
                            Logger.shared.log("InAppPurchaseManager", "Sent restored receipt")
                        }),
                        forKey: "restore"
                    )
                } else {
                    onRestoreCompletion(.succeed(false))
                }
            }
        }
    }
    
    private func failRestoring() {
        Queue.mainQueue().async {
            if let onRestoreCompletion = self.onRestoreCompletion {
                onRestoreCompletion(.failed)
                self.onRestoreCompletion = nil
            }
        }
    }
}



final class PendingInAppPurchaseState: Codable {
    enum Purpose: Codable {
        enum DecodingError: Error { case generic }
        enum CodingKeys: String, CodingKey {
            case type, peer, peers, boostPeer, additionalPeerIds, countries, onlyNewSubscribers, showWinners
            case prizeDescription, randomId, untilDate, stars, users, text, entities
        }
        
        enum PurposeType: Int32 {
            case subscription, upgrade, restore, gift, giftCode, giveaway, stars, starsGift, starsGiveaway
        }
        
        case subscription
        case upgrade
        case restore
        case gift(peerId: EnginePeer.Id)
        case giftCode(peerIds: [EnginePeer.Id], boostPeer: EnginePeer.Id?, text: String?, entities: [MessageTextEntity]?)
        case giveaway(boostPeer: EnginePeer.Id, additionalPeerIds: [EnginePeer.Id], countries: [String], onlyNewSubscribers: Bool, showWinners: Bool, prizeDescription: String?, randomId: Int64, untilDate: Int32)
        case stars(count: Int64, peerId: EnginePeer.Id?)
        case starsGift(peerId: EnginePeer.Id, count: Int64)
        case starsGiveaway(stars: Int64, boostPeer: EnginePeer.Id, additionalPeerIds: [EnginePeer.Id], countries: [String], onlyNewSubscribers: Bool, showWinners: Bool, prizeDescription: String?, randomId: Int64, untilDate: Int32, users: Int32)
        
        public init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)

            let type = PurposeType(rawValue: try container.decode(Int32.self, forKey: .type))
            switch type {
            case .subscription:
                self = .subscription
            case .upgrade:
                self = .upgrade
            case .restore:
                self = .restore
            case .gift:
                self = .gift(
                    peerId: EnginePeer.Id(try container.decode(Int64.self, forKey: .peer))
                )
            case .giftCode:
                self = .giftCode(
                    peerIds: try container.decode([Int64].self, forKey: .peers).map { EnginePeer.Id($0) },
                    boostPeer: try container.decodeIfPresent(Int64.self, forKey: .boostPeer).flatMap({ EnginePeer.Id($0) }),
                    text: try container.decodeIfPresent(String.self, forKey: .text),
                    entities: try container.decodeIfPresent([MessageTextEntity].self, forKey: .entities)
                )
            case .giveaway:
                self = .giveaway(
                    boostPeer: EnginePeer.Id(try container.decode(Int64.self, forKey: .boostPeer)),
                    additionalPeerIds: try container.decode([Int64].self, forKey: .additionalPeerIds).map { EnginePeer.Id($0) },
                    countries: try container.decodeIfPresent([String].self, forKey: .countries) ?? [],
                    onlyNewSubscribers: try container.decode(Bool.self, forKey: .onlyNewSubscribers),
                    showWinners: try container.decodeIfPresent(Bool.self, forKey: .showWinners) ?? false,
                    prizeDescription: try container.decodeIfPresent(String.self, forKey: .prizeDescription),
                    randomId: try container.decode(Int64.self, forKey: .randomId),
                    untilDate: try container.decode(Int32.self, forKey: .untilDate)
                )
            case .stars:
                self = .stars(
                    count: try container.decode(Int64.self, forKey: .stars),
                    peerId: try container.decodeIfPresent(EnginePeer.Id.self, forKey: .peer)
                )
            case .starsGift:
                self = .starsGift(
                    peerId: EnginePeer.Id(try container.decode(Int64.self, forKey: .peer)),
                    count: try container.decode(Int64.self, forKey: .stars)
                )
            case .starsGiveaway:
                self = .starsGiveaway(
                    stars: try container.decode(Int64.self, forKey: .stars),
                    boostPeer: EnginePeer.Id(try container.decode(Int64.self, forKey: .boostPeer)),
                    additionalPeerIds: try container.decode([Int64].self, forKey: .additionalPeerIds).map { EnginePeer.Id($0) },
                    countries: try container.decodeIfPresent([String].self, forKey: .countries) ?? [],
                    onlyNewSubscribers: try container.decode(Bool.self, forKey: .onlyNewSubscribers),
                    showWinners: try container.decodeIfPresent(Bool.self, forKey: .showWinners) ?? false,
                    prizeDescription: try container.decodeIfPresent(String.self, forKey: .prizeDescription),
                    randomId: try container.decode(Int64.self, forKey: .randomId),
                    untilDate: try container.decode(Int32.self, forKey: .untilDate),
                    users: try container.decode(Int32.self, forKey: .users)
                )
            default:
                throw DecodingError.generic
            }
        }
        
        public func encode(to encoder: Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            
            switch self {
            case .subscription:
                try container.encode(PurposeType.subscription.rawValue, forKey: .type)
            case .upgrade:
                try container.encode(PurposeType.upgrade.rawValue, forKey: .type)
            case .restore:
                try container.encode(PurposeType.restore.rawValue, forKey: .type)
            case let .gift(peerId):
                try container.encode(PurposeType.gift.rawValue, forKey: .type)
                try container.encode(peerId.toInt64(), forKey: .peer)
            case let .giftCode(peerIds, boostPeer, text, entities):
                try container.encode(PurposeType.giftCode.rawValue, forKey: .type)
                try container.encode(peerIds.map { $0.toInt64() }, forKey: .peers)
                try container.encodeIfPresent(boostPeer?.toInt64(), forKey: .boostPeer)
                try container.encodeIfPresent(text, forKey: .text)
                try container.encodeIfPresent(entities, forKey: .entities)
            case let .giveaway(boostPeer, additionalPeerIds, countries, onlyNewSubscribers, showWinners, prizeDescription, randomId, untilDate):
                try container.encode(PurposeType.giveaway.rawValue, forKey: .type)
                try container.encode(boostPeer.toInt64(), forKey: .boostPeer)
                try container.encode(additionalPeerIds.map { $0.toInt64() }, forKey: .additionalPeerIds)
                try container.encode(countries, forKey: .countries)
                try container.encode(onlyNewSubscribers, forKey: .onlyNewSubscribers)
                try container.encode(showWinners, forKey: .showWinners)
                try container.encodeIfPresent(prizeDescription, forKey: .prizeDescription)
                try container.encode(randomId, forKey: .randomId)
                try container.encode(untilDate, forKey: .untilDate)
            case let .stars(count, peerId):
                try container.encode(PurposeType.stars.rawValue, forKey: .type)
                try container.encode(count, forKey: .stars)
                if let peerId {
                    try container.encode(peerId, forKey: .peer)
                }
            case let .starsGift(peerId, count):
                try container.encode(PurposeType.starsGift.rawValue, forKey: .type)
                try container.encode(peerId.toInt64(), forKey: .peer)
                try container.encode(count, forKey: .stars)
            case let .starsGiveaway(stars, boostPeer, additionalPeerIds, countries, onlyNewSubscribers, showWinners, prizeDescription, randomId, untilDate, users):
                try container.encode(PurposeType.starsGiveaway.rawValue, forKey: .type)
                try container.encode(stars, forKey: .stars)
                try container.encode(boostPeer.toInt64(), forKey: .boostPeer)
                try container.encode(additionalPeerIds.map { $0.toInt64() }, forKey: .additionalPeerIds)
                try container.encode(countries, forKey: .countries)
                try container.encode(onlyNewSubscribers, forKey: .onlyNewSubscribers)
                try container.encode(showWinners, forKey: .showWinners)
                try container.encodeIfPresent(prizeDescription, forKey: .prizeDescription)
                try container.encode(randomId, forKey: .randomId)
                try container.encode(untilDate, forKey: .untilDate)
                try container.encode(users, forKey: .users)
            }
        }
        
        init(appStorePurpose: AppStoreTransactionPurpose) {
            switch appStorePurpose {
            case .subscription:
                self = .subscription
            case .upgrade:
                self = .upgrade
            case .restore:
                self = .restore
            case let .gift(peerId, _, _):
                self = .gift(peerId: peerId)
            case let .giftCode(peerIds, boostPeer, _, _, text, entities):
                self = .giftCode(peerIds: peerIds, boostPeer: boostPeer, text: text, entities: entities)
            case let .giveaway(boostPeer, additionalPeerIds, countries, onlyNewSubscribers, showWinners, prizeDescription, randomId, untilDate, _, _):
                self = .giveaway(boostPeer: boostPeer, additionalPeerIds: additionalPeerIds, countries: countries, onlyNewSubscribers: onlyNewSubscribers, showWinners: showWinners, prizeDescription: prizeDescription, randomId: randomId, untilDate: untilDate)
            case let .stars(count, _, _, peerId):
                self = .stars(count: count, peerId: peerId)
            case let .starsGift(peerId, count, _, _):
                self = .starsGift(peerId: peerId, count: count)
            case let .starsGiveaway(stars, boostPeer, additionalPeerIds, countries, onlyNewSubscribers, showWinners, prizeDescription, randomId, untilDate, _, _, users):
                self = .starsGiveaway(stars: stars, boostPeer: boostPeer, additionalPeerIds: additionalPeerIds, countries: countries, onlyNewSubscribers: onlyNewSubscribers, showWinners: showWinners, prizeDescription: prizeDescription, randomId: randomId, untilDate: untilDate, users: users)
            case .authCode:
                fatalError("notSupported")
            }
        }
        
        func appStorePurpose(product: InAppPurchaseManager.Product?) -> AppStoreTransactionPurpose {
            let (currency, amount) = product?.priceCurrencyAndAmount ?? ("", 0)
            switch self {
            case .subscription:
                return .subscription
            case .upgrade:
                return .upgrade
            case .restore:
                return .restore
            case let .gift(peerId):
                return .gift(peerId: peerId, currency: currency, amount: amount)
            case let .giftCode(peerIds, boostPeer, text, entities):
                return .giftCode(peerIds: peerIds, boostPeer: boostPeer, currency: currency, amount: amount, text: text, entities: entities)
            case let .giveaway(boostPeer, additionalPeerIds, countries, onlyNewSubscribers, showWinners, prizeDescription, randomId, untilDate):
                return .giveaway(boostPeer: boostPeer, additionalPeerIds: additionalPeerIds, countries: countries, onlyNewSubscribers: onlyNewSubscribers, showWinners: showWinners, prizeDescription: prizeDescription, randomId: randomId, untilDate: untilDate, currency: currency, amount: amount)
            case let .stars(count, peerId):
                return .stars(count: count, currency: currency, amount: amount, peerId: peerId)
            case let .starsGift(peerId, count):
                return .starsGift(peerId: peerId, count: count, currency: currency, amount: amount)
            case let .starsGiveaway(stars, boostPeer, additionalPeerIds, countries, onlyNewSubscribers, showWinners, prizeDescription, randomId, untilDate, users):
                return .starsGiveaway(stars: stars, boostPeer: boostPeer, additionalPeerIds: additionalPeerIds, countries: countries, onlyNewSubscribers: onlyNewSubscribers, showWinners: showWinners, prizeDescription: prizeDescription, randomId: randomId, untilDate: untilDate, currency: currency, amount: amount, users: users)
            }
        }
    }
    
    let productId: String
    let purpose: Purpose
        
    init(productId: String, purpose: Purpose) {
        self.productId = productId
        self.purpose = purpose
    }
    
}

private func pendingInAppPurchaseState(engine: TelegramEngine, productId: String) -> Signal<PendingInAppPurchaseState?, NoError> {
    let key = EngineDataBuffer(length: 8)
    key.setInt64(0, value: Int64(bitPattern: productId.persistentHashValue))
    
    return engine.data.get(TelegramEngine.EngineData.Item.ItemCache.Item(collectionId: ApplicationSpecificItemCacheCollectionId.pendingInAppPurchaseState, id: key))
    |> map { entry -> PendingInAppPurchaseState? in
        return entry?.get(PendingInAppPurchaseState.self)
    }
}

private func updatePendingInAppPurchaseState(engine: TelegramEngine, productId: String, content: PendingInAppPurchaseState?) -> Signal<Never, NoError> {
    let key = EngineDataBuffer(length: 8)
    key.setInt64(0, value: Int64(bitPattern: productId.persistentHashValue))
    
    if let content = content {
        return engine.itemCache.put(collectionId: ApplicationSpecificItemCacheCollectionId.pendingInAppPurchaseState, id: key, item: content)
    } else {
        return engine.itemCache.remove(collectionId: ApplicationSpecificItemCacheCollectionId.pendingInAppPurchaseState, id: key)
    }
}

struct InAppPurchaseEnvironment {
    let accountPeerId: String
    let store: PlatformStore?
    let sendReceipt: (Data, AppStoreTransactionPurpose) -> Signal<Never, AssignAppStoreTransactionError>
    let pendingState: (String) -> Signal<PendingInAppPurchaseState?, NoError>
    let updatePendingState: (String, PendingInAppPurchaseState?) -> Signal<Never, NoError>

    static func live(engine: TelegramEngine) -> InAppPurchaseEnvironment {
        return InAppPurchaseEnvironment(
            accountPeerId: "\(engine.account.peerId.toInt64())",
            store: Platform.current.store,
            sendReceipt: { receiptData, purpose in
                return engine.payments.sendAppStoreReceipt(receipt: receiptData, purpose: purpose)
            },
            pendingState: { productId in
                return pendingInAppPurchaseState(engine: engine, productId: productId)
            },
            updatePendingState: { productId, content in
                return updatePendingInAppPurchaseState(engine: engine, productId: productId, content: content)
            }
        )
    }
}

extension InAppPurchaseManager: InAppPurchaseManagerProtocol {}

extension InAppPurchaseProduct {
    convenience init(_ product: PlatformStoreProduct) {
        let id = product.identifier
        let isSubscription = product.isSubscription ?? (id.hasSuffix(".monthly") || id.hasSuffix(".annual") || id.hasSuffix(".semiannual"))
        self.init(id: id, isSubscription: isSubscription, price: product.price, priceLocale: product.priceLocale, storeProduct: product)
    }
}
