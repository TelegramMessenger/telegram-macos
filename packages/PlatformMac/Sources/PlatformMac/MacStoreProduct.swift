import PlatformServices
import StoreKit

extension SKProduct: PlatformStoreProduct {
    public var isSubscription: Bool {
        if #available(macOS 10.14, *) { return subscriptionGroupIdentifier != nil }
        if #available(macOS 10.13.2, *) { return subscriptionPeriod != nil }
        return productIdentifier.hasSuffix(".monthly") || productIdentifier.hasSuffix(".annual") || productIdentifier.hasSuffix(".semiannual")
    }
}
