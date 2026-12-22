import Foundation

public protocol PlatformStoreProduct: AnyObject {
    var productIdentifier: String { get }
    var price: NSDecimalNumber { get }
    var priceLocale: Locale { get }
    var isSubscription: Bool { get }
}
