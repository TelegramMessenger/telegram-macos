import Foundation

public final class PlatformStoreProduct {
    public let identifier: String
    public let isSubscription: Bool?
    public let price: NSDecimalNumber
    public let priceLocale: Locale
    public let native: AnyObject?

    public init(identifier: String, isSubscription: Bool?, price: NSDecimalNumber, priceLocale: Locale, native: AnyObject? = nil) {
        (self.identifier, self.isSubscription, self.price, self.priceLocale, self.native) = (identifier, isSubscription, price, priceLocale, native)
    }
}

public struct PlatformStoreError: Error {
    public enum Reason: Hashable {
        case cancelled, network, notAllowed, other
    }

    public let reason: Reason
    public let message: String

    public init(_ reason: Reason, message: String) {
        (self.reason, self.message) = (reason, message)
    }
}

public enum PlatformPurchaseState {
    case purchasing, purchased, restored, deferred, failed(PlatformStoreError?)
}

public protocol PlatformPurchase: AnyObject {
    var transactionIdentifier: String? { get }
    var originalTransactionIdentifier: String? { get }
    var productIdentifier: String { get }
    var applicationUsername: String? { get }
    var state: PlatformPurchaseState? { get }
    func finish()
}

public enum PlatformStoreEvent {
    case updated([PlatformPurchase]), restored, restoreFailed(PlatformStoreError?)
}

public protocol PlatformStore: AnyObject {
    var canMakePayments: Bool { get }
    var purchases: [PlatformPurchase] { get }
    func receipt() throws -> Data?
    func products(_ identifiers: Set<String>, completion: @escaping (Result<[PlatformStoreProduct], Error>) -> Void)
    func buy(_ product: PlatformStoreProduct, quantity: Int, username: String)
    func restorePurchases()
    func observe(_ handler: @escaping (PlatformStoreEvent) -> Void) -> PlatformObservation
}
